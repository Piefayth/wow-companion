"""Every word the checklist's Explore tab shows, drawn and read back (python -I
tools/test_checklist_window.py [worlds] [seed]; needs `pip install lupa`).

A cell and a question are never called complete, done or finished (the player, 2026-12-02: a
cell has open questions, never "complete"), and the tab is spare with words (the player,
2026-12-02: "too many words everywhere"): no "not on this map", no "again", no cut-off text
(an ellipsis), no count of a zone's questions, and a question's short line under its row at
most SHORT characters. The rules are about what the player sees, so this draws it: the real Style.lua and the whole of Harvest_Checklist (Grid, Records, Sources,
Checklist, QuestionRules, Questions, Window) load under Lua 5.1 on a stand-in of the game's
frames that keeps every text set on them. Each world is a random journal of Harvest's records
(tools/test_checklist.py's generator: two characters, their quests turned in, logs and levels,
givers' lists and hand-ins) on one zone, with a random quest database behind a stand-in of
Polestar's Codex, or none. The tab is shown (its heading, counts and band), then with the
controller and with the mouse the cursor is put on every cell, every question's
row drawn and hovered (its short line, and its tooltip: why it is asked, the lists it read), the
menu read (out to the continent and into the child zone, each drawn), the zoom mode's prompts
drawn, and the Record notice shown; the AddOns list's title and notes are read from the .toc. No
text shown may hold those words, and every kind of question must have been drawn across the
worlds: the first world is planted (planted()) to hold each kind, a creature new to the database,
pins and a pan, so that holds by construction for every seed; the rest are random. The map's pins are drawn, with the whole zone in view and then zoomed in with the right
stick and panned with the left: every pin stands exactly on the spot of a thing with open
questions (C.Things: a creature's spot, an object's cell's middle), or on the top of the first
patch of one that roams (its patches each a shaded disc, their edge dashed), its spot in the view,
no frame round it clipping it (never cut by the view's edge); an area (where a creature may stand)
is drawn only while a row of its creature is lit, exactly those overlapping the cell; no two pins nearer than a
pin's width (PIN), and every thing with open questions a pin's width inside the view within a pin's
width of one; the
pins over the part two views share the same in both (a pan moves none). No frame is made with a parent once the tab is
built (WC.ChildFrame).
With the controller the page is one stop for Blizzard's cursor (the map: no other button of the
page is one, the band being ignored by it) and walks its own cursor, through the keys the page
holds while Blizzard's is on the map (d-pad, cross, circle; none with it elsewhere, a tab): the
band is always the cursor's cell (the d-pad moving the cursor moves the band, the player,
2026-12-03); cross on a cell goes into its list, lighting its first row, the cell unchanged, and
on a cell with no rows does nothing and is not named; down lights every row in turn and stops at
the last (the answered among them, after their label, no stop), cross on a question aims;
up from the first row stays on it; circle from the list is the map, the cursor on the same cell,
and on the map circle is the window's own (closing it); the foot names what cross and circle do.
A redraw with fewer rows keeps
the lit row on one shown. Blizzard's cursor never leaves the map in all of it (it went to the
tabs, where cross changed the tab, 2026-12-02). A creature Harvest saw that the database lacks
is marked new, and only it; square aims at a cell exactly while its ground is not walked. Then 400 random presses (d-pad, cross, circle, triangle and its
items, R3, L1/R1 away and back), each followed by a frame: after each the page's cursor is in one
legal state and the keys it holds and the foot's words are exactly that state's.

"""
import multiprocessing
import os
import random
import re
import sys

from lupa import lua51

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import test_checklist as tc  # noqa: E402 (the journal and database generators)

ROOT = os.path.join(HERE, "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")
ADDON = os.path.join(ROOT, "addon", "Harvest_Checklist")
FILES = ["Game.lua", "Grid.lua", "Records.lua", "Sources.lua", "Checklist.lua", "QuestionRules.lua", "Questions.lua", "Book.lua", "Find.lua", "MapArt.lua",
         "Window.lua", "BookTab.lua"]
BANNED = re.compile(r"\b(complete|completed|done|finished)\b", re.I)
WORDY = re.compile(r"not on this map|\bagain\b|\.\.\.|\u2026|questions in this zone|\d+ open, \d+ answered", re.I)
SHORT = 40  # a row's short line, at most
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
	GetVerticalScroll = function() return 0 end, GetVerticalScrollRange = function() return 0 end,
	GetStringHeight = function() return 12 end, GetStringWidth = function() return 50 end,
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
	IsVisible = function(s) return s.shown end, IsShown = function(s) return s.shown end,
	Show = function(s) s.shown = true end, Hide = function(s) s.shown = false end,
	SetShown = function(s, v) s.shown = v and true or false end,
	IsMouseOver = function() return false end,
	SetClipsChildren = function(s, on) s.clips = on end,
	SetDesaturated = function(s, on) s.desat = on and true or false end,
	SetAtlas = function(s, name) s.atlas = name end,
	SetColorTexture = function(s) s.atlas, s.texture = nil, nil end,
	SetTexture = function(s, file) s.atlas, s.texture = nil, file end,
	SetPoint = function(s, point, rel, _, x, y)
		if type(rel) == "table" then s.anchor = rel end
		if point == "CENTER" and type(x) == "number" then s.cx, s.cy = x, y end
		if point == "TOPLEFT" and type(x) == "number" then s.ox, s.oy = x, y end
	end,
	AddLine = function(_, t) if type(t) == "string" and t ~= "" then SHOWN[#SHOWN + 1] = t end end,
	GetParent = function(s) return s.parent end, SetParent = function(s, p) s.parent = p end,
	CreateTexture = function(s) return region(s) end, CreateFontString = function(s) return region(s) end,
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
Region.__index = function(_, k) return methods[k] or function(_, ...) leak(k, ...) end end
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
Enum = { UIMapType = { Cosmic = 0, World = 1, Continent = 2, Zone = 3 } }
UnitClass = function() return "Warrior", "WARRIOR", 1 end
UnitFactionGroup = function() return "Horde" end
WowCompanion_Glyph = function(name) return "[" .. name .. "]" end
C_CVar = { GetCVar = function(name) return name == "nameplateMaxDistance" and "45" or "1" end }
C_QuestLog = { IsQuestFlaggedCompleted = function() return false end, GetTitleForQuestID = function() return nil end,
	ReadyForTurnIn = function(q) return q % 3 == 0 end, IsOnQuest = function(q) return q % 3 == 1 end, RequestLoadQuestByID = function() end }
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
}
MOUSE = false
WC = {
	Mouse = function() return MOUSE end,
	Has = function() return false end, Use = function() return {} end,
	Safely = function(_, fn, ...) return fn(...) end,
	HasAtlas = function() return { width = 32, height = 32 } end, Module = function() return { On = function() end } end,
	MarkFocusable = function() end, MarkIgnored = function() end, RereadCursor = function() end,
	AimCursor = function(_, b) SELECT(b) end, MarkIgnored = function(f) f.ignored = true end, IsFocused = function() return true end,
	Perf = { Wrap = function(_, fn) return fn end },
	Window = { Menu = function() end },
	Companion = { LOG_KEEP = 300, window = function() return WINDOW end,
		AddTab = function(name, build) TABS[#TABS + 1] = { name = name, build = build } TAB = TAB or TABS[1] end },
	ScrollBar = { ROOM = 20, Build = function(parent) return CreateFrame("Frame", nil, parent) end },
}
TABS = {}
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
Harvest = { On = function(fn) HARVEST_ON = fn end }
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
	"C_CVar", "C_Texture", "C_GamePad" }) do
	for k, fn in pairs(_G[ns]) do
		if type(fn) == "function" then _G[ns][k] = wrap(ns .. "." .. k, fn) end
	end
end
for _, k in ipairs({ "UnitClass", "UnitFactionGroup", "GetPlayerFacing" }) do _G[k] = wrap(k, _G[k]) end
"""
# the calls a world may hide (HIDE), all of the game's answers this addon reads but those that make
# a map a map (its size, type, art and the player's map: hidden, there is no map to draw)
HIDEABLE = ["C_TooltipInfo.GetHyperlink", "C_Item.GetItemNameByID", "C_Item.GetItemQualityByID", "C_Item.GetItemIconByID",
            "C_Item.GetItemInfoInstant", "C_QuestLog.GetTitleForQuestID", "C_QuestLog.IsQuestFlaggedCompleted",
            "C_QuestLog.ReadyForTurnIn", "C_QuestLog.IsOnQuest", "C_Spell.GetSpellName", "C_Spell.GetSpellTexture",
            "C_CurrencyInfo.GetCoinTextureString", "C_Map.GetPlayerMapPosition", "C_Map.GetMapInfoAtPosition",
            "C_Map.GetMapRectOnMap", "C_Map.GetWorldPosFromMapPos", "C_Map.GetMapChildrenInfo",
            "C_Map.GetMapHighlightInfoAtPosition", "C_Map.GetMapArtLayerTextures", "C_MapExplorationInfo.GetExploredMapTextures",
            "C_CVar.GetCVar", "C_Texture.GetAtlasInfo", "C_GamePad.GetDeviceMappedState", "UnitClass", "UnitFactionGroup",
            "GetPlayerFacing"]
TIP_SHAPES = ["whole", "one", "empty", "bare"]

DRAW = r"""
local C = HarvestChecklist
local page = CreateFrame("Frame")
SHOWN[#SHOWN + 1] = TAB.name
TAB.build(page)
-- the Compendium, built hidden with the window as the game builds every tab
BOOKPAGE = CreateFrame("Frame")
BOOKPAGE.shown = false
SHOWN[#SHOWN + 1] = TABS[2].name
TABS[2].build(BOOKPAGE)
-- the list's scroll as the game lays it (the list 250 wide, less the cut's sides and its bar)
HarvestChecklist.BookScroll.w = 226
BUILT = true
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
page.scripts.OnShow(page)
frames(400)
local kinds, subs, prompts = {}, {}, {}
PIN = 16 -- Window.lua's
PINPROBLEMS = {}
local function problem(...) PINPROBLEMS[#PINPROBLEMS + 1] = string.format(...) end
-- a disc's shade by its colour's alpha (MapArt.LOOK's roam, area: the palette Window.lua draws with)
local DISC = [[Interface\CharacterFrame\TempPortraitAlphaMask]]
local function shade(f, a)
	local c = rawget(f, "colour")
	return rawget(f, "texture") == DISC and c and c[4] and math.abs(c[4] - a) < 1e-6
end
function ROAMING(f) return shade(f, HarvestChecklist.MapArt.LOOK.roam[4]) end
function AREAOF(f) return shade(f, HarvestChecklist.MapArt.LOOK.area[4]) end
ROAMS = 0
-- The pins drawn now, checked against the things: each { x, y } on the canvas, and the view
-- (x0, x1, y0, y1 in the canvas's pixels, from the pins' layer's place on the map)
local function pinsNow(label)
	local out, layer = {}, nil
	for _, f in ipairs(FRAMES) do
		local cx = rawget(f, "cx")
		if f.shown and rawget(f, "atlas") and rawget(f, "anchor") == f.parent and cx then
			out[#out + 1] = { cx, -f.cy } -- placed down from the layer's top
			layer = f.parent
			local up = f
			while up do
				if rawget(up, "clips") then problem("%s: a pin at %.1f, %.1f under a frame that clips it", label, cx, -f.cy) end
				up = rawget(up, "parent")
			end
		end
	end
	local spots, m = {}, C.Map(MAP)
	if not layer then
		-- none drawn: only a view of the whole zone must show one when there are things
		for _, t in ipairs(label == "whole zone" and C.Things(MAP) or {}) do
			if t.open > 0 and t.kind ~= "area" then problem("%s: things with open questions and no pin", label) break end
		end
		return out
	end
	local view = rawget(layer, "anchor")
	local x0, y0 = -(rawget(layer, "ox") or 0), rawget(layer, "oy") or 0
	local x1, y1 = x0 + view.w, y0 + view.h
	-- a roaming creature's patches in view each a disc, its icon on its first patch's top; a spot
	-- or an object a pin; an area nothing (only its row lit shows it: focusIs)
	local rims, discs = {}, 0
	for _, t in ipairs(C.Things(MAP)) do
		if t.open > 0 and t.kind == "roams" then
			for i, p in ipairs(t.patches) do
				local x, y, r = p.x / m.w * layer.w, p.y / m.h * layer.h, math.max(p.r / m.w * layer.w, 1)
				if x + r >= x0 and x - r <= x1 and y + r >= y0 and y - r <= y1 then
					discs = discs + 1
					if i == 1 and y - r >= y0 and x >= x0 and x <= x1 then rims[#rims + 1] = { x, y - r } end
				end
			end
		elseif t.open > 0 and t.kind ~= "area" then
			local u, v
			if t.x then u, v = t.x / m.w, t.y / m.h else
				u, v = (t.cell % m.cols + 0.5) * C.Grid.CELL / m.w, (math.floor(t.cell / m.cols) + 0.5) * C.Grid.CELL / m.h
			end
			spots[#spots + 1] = { u * layer.w, v * layer.h }
		end
	end
	local drawn, dashes = 0, 0
	for _, f in ipairs(FRAMES) do
		if f.shown and rawget(f, "texture") == [[Interface\CharacterFrame\TempPortraitAlphaMask]] and ROAMING(f) then drawn = drawn + 1 end
		if f.shown and rawget(f, "line") then dashes = dashes + 1 end
	end
	if drawn ~= discs then problem("%s: %d roaming patches drawn, %d in view", label, drawn, discs) end
	if dashes > 0 and discs == 0 or label == "whole zone" and discs > 0 and dashes == 0 then
		problem("%s: %d roaming patches in view, %d dashes of their edge", label, discs, dashes)
	end
	if discs > 0 then ROAMS = ROAMS + 1 end
	local function near(a, b, d) return (a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 < d * d end
	local pins = {}
	for _, p in ipairs(out) do
		local on, rim = false, false
		for _, sp in ipairs(spots) do
			if math.abs(sp[1] - p[1]) < 1e-6 and math.abs(sp[2] - p[2]) < 1e-6 then on = true end
		end
		for _, sp in ipairs(rims) do
			if math.abs(sp[1] - p[1]) < 1e-6 and math.abs(sp[2] - p[2]) < 1e-6 then rim = true end
		end
		if not (on or rim) then problem("%s: a pin at %.2f, %.2f on no thing's spot", label, p[1], p[2]) end
		if on then pins[#pins + 1] = p end
		if p[1] < x0 - 1e-6 or p[1] > x1 + 1e-6 or p[2] < y0 - 1e-6 or p[2] > y1 + 1e-6 then
			problem("%s: a pin at %.1f, %.1f outside the view %.1f..%.1f, %.1f..%.1f", label, p[1], p[2], x0, x1, y0, y1)
		end
	end
	for i, p in ipairs(pins) do
		for j = i + 1, #pins do
			if near(p, pins[j], PIN - 1e-6) then problem("%s: pins at %.1f, %.1f and %.1f, %.1f nearer than a pin", label, p[1], p[2], pins[j][1], pins[j][2]) end
		end
	end
	for _, sp in ipairs(rims) do
		local by = false
		for _, p in ipairs(out) do
			if math.abs(sp[1] - p[1]) < 1e-6 and math.abs(sp[2] - p[2]) < 1e-6 then by = true end
		end
		if not by then problem("%s: an area's icon at %.1f, %.1f not drawn", label, sp[1], sp[2]) end
	end
	out = pins
	for _, sp in ipairs(spots) do
		-- a pin's width inside the view: nearer its edge, the pin it joined may stand outside
		if sp[1] >= x0 + PIN and sp[1] <= x1 - PIN and sp[2] >= y0 + PIN and sp[2] <= y1 - PIN then
			local by = false
			for _, p in ipairs(out) do
				if near(sp, p, PIN) then by = true end
			end
			if not by then problem("%s: a thing at %.1f, %.1f in view with no pin within a pin's width", label, sp[1], sp[2]) end
		end
	end
	return out, { x0, x1, y0, y1 }
end
local pins0 = pinsNow("whole zone")
PINS = #pins0
-- zoomed in with the right stick, then panned with the left: the pins over what both views show
-- are the same
local function inside(p, v) return p[1] >= v[1] and p[1] <= v[2] and p[2] >= v[3] and p[2] <= v[4] end
local function keyed(list, v)
	local out = {}
	for _, p in ipairs(list) do
		if inside(p, v) then out[#out + 1] = ("%.4f %.4f"):format(p[1], p[2]) end
	end
	table.sort(out)
	return table.concat(out, ",")
end
WINDOW = {}
page.pad.stick()
STICKS = { { x = 0, y = 0 }, { x = 0, y = 1 } }
frames(2)
STICKS = { { x = 0, y = 0 }, { x = 0, y = 0 } }
frames(1)
local a, va = pinsNow("zoomed")
STICKS = { { x = 0.4, y = -0.3 }, { x = 0, y = 0 } }
frames(1)
STICKS = { { x = 0, y = 0 }, { x = 0, y = 0 } }
frames(1)
local b, vb = pinsNow("panned")
if va and vb then
	PANNED = va[1] ~= vb[1] or va[3] ~= vb[3]
	if keyed(a, vb) ~= keyed(b, va) then problem("a pan moved the pins: %s against %s", keyed(a, vb), keyed(b, va)) end
end
page.pad.stick()
STICKS, WINDOW = nil, nil
frames(1)
-- the frames pred holds of, found again only once frames were made (asking all of them, textures
-- and all, at every row visited was most of the test's time)
local among = {}
local function AMONG(name, pred)
	local c = among[name]
	if not c or c.n ~= #FRAMES then
		c = { n = #FRAMES, list = {} }
		for _, f in ipairs(FRAMES) do
			if pred(f) then c.list[#c.list + 1] = f end
		end
		among[name] = c
	end
	return c.list
end
local function rowsShown()
	local out = {}
	for _, f in ipairs(AMONG("rows", function(f) return rawget(f, "entry") ~= nil end)) do
		if rawget(f, "entry") and f.shown then out[#out + 1] = f end
	end
	table.sort(out, function(a, b) return a.top < b.top end)
	return out
end
NEWS, FOCUSED = 0, 0
-- the areas drawn are exactly those of the creature the lit row (its short line shown) asks
-- about that overlap the band's cell: where it may stand, shown only while its row is lit
local function focusIs(cell, where)
	local q
	for _, f in ipairs(rowsShown()) do
		if f.sub.shown and rawget(f, "question") then q = f.question end
	end
	local m, want = C.Map(MAP), 0
	if q and q.npc then
		local cx, cy = (cell % m.cols + 0.5) * C.Grid.CELL, (math.floor(cell / m.cols) + 0.5) * C.Grid.CELL
		local half = C.Grid.CELL / 2 * math.sqrt(2)
		for _, t in ipairs(C.Things(MAP)) do
			if t.npc == q.npc and t.kind == "area" and (t.x - cx) ^ 2 + (t.y - cy) ^ 2 <= (t.r + half) ^ 2 then want = want + 1 end
		end
	end
	local got = 0
	for _, f in ipairs(AMONG("discs", function(f) return rawget(f, "texture") == DISC end)) do
		if f.shown and AREAOF(f) then got = got + 1 end
	end
	if got ~= want then problem("cell %d, %s: %d areas drawn, the lit row's creature has %d here", cell, where, got, want) end
	if got > 0 then FOCUSED = FOCUSED + 1 end
end
function style(f, q, cell)
	local isNew = C.Sources.State() == "ready"
		and (q.npc and not C.Sources.Npc(q.npc) or (not q.npc and q.object and not C.Sources.Object(q.object))) or false
	if (f.text.text:find("new|r", 1, true) ~= nil) ~= isNew then problem("cell %d: %s new %s, its row: %s", cell, q.key, tostring(isNew), f.text.text) end
	if isNew then NEWS = NEWS + 1 end
end
-- the controller's walk down the rows, as Blizzard's cursor takes the rows' overrides
local function says(key, words)
	for _, p in ipairs(page.pad.prompts()) do
		if p[1] == key and p[2] == words then return true end
	end
end
-- the row the page's cursor lights, and how many are lit
local function litRow()
	local at, n = nil, 0
	for _, f in ipairs(rowsShown()) do
		if f.lit.shown then at, n = f, n + 1 end
	end
	return at, n
end
-- whether the band shows cell's list: its open questions, every one (the map MAP)
local function bandIs(cell)
	local want, got = {}, {}
	for _, q in ipairs(C.CellQuestions(MAP, cell) or {}) do
		if q.open then want[#want + 1] = q.key end
	end
	for _, f in ipairs(rowsShown()) do
		local q = rawget(f, "question")
		if q and q.open then got[#got + 1] = q.key end
	end
	table.sort(want)
	table.sort(got)
	return table.concat(want, ",") == table.concat(got, ",")
end
-- on the map: no row lit, circle the window's, cross named exactly while the cell has rows
local function onMap()
	return not litRow() and not page.pad.circle and (says("PAD1", "List") or false) == (#rowsShown() > 0)
end
local function ignored(f)
	while f do
		if rawget(f, "ignored") then return true end
		f = rawget(f, "parent")
	end
	return false
end
-- Blizzard's stops on the page: its buttons not ignored
local function stops()
	local out = {}
	for _, f in ipairs(FRAMES) do
		if f.kind == "Button" and not ignored(f) then
			local up = f
			while up and up ~= page do up = rawget(up, "parent") end
			if up then out[#out + 1] = f end
		end
	end
	return out
end
function walk(cell, map, visit)
	local function lit(want, what)
		local f, n = litRow()
		if n > 1 or f ~= want then problem("cell %d: %s: lit %s of %d", cell, what, tostring(f and f.top), n) end
	end
	if not onMap() then problem("cell %d: on the map circle is not the window's, or cross named %s with %d rows", cell, tostring(says("PAD1", "List")), #rowsShown()) end
	if not bandIs(cell) then problem("cell %d: the d-pad onto it left the band on another cell", cell) end
	page.pad.cross()
	local shown = rowsShown()
	if #shown == 0 then return lit(nil, "no rows") end
	lit(shown[1], "cross on the cell")
	if not bandIs(cell) then problem("cell %d: cross into the list changed the cell", cell) end
	local seen = {}
	local before = #rowsShown()
	for _ = 1, 200 do
		local f = litRow()
		if not f then return problem("cell %d: no row lit in the list", cell) end
		seen[f] = true
		visit(f)
		if not (page.pad.circle and says("PAD2", "Map")) then problem("cell %d: circle not back to the map, or unsaid", cell) end
		if not rawget(f, "question") then problem("cell %d: a row lit that is no question", cell) end
		page.pad.cross()
		-- a press never changes the rows (the player, 2026-12-04: no group is a row that opens in place)
		if #rowsShown() ~= before then problem("cell %d: cross changed the rows from %d to %d", cell, before, #rowsShown()) end
		page.pad.move(0, 1)
		if litRow() == f then break end
	end
	for _, r in ipairs(rowsShown()) do
		if not seen[r] then problem("cell %d: a row the page's cursor never reaches", cell) end
	end
	-- up to the top, held there; circle out; cross back in
	for _ = 1, 200 do page.pad.move(0, -1) end
	lit(rowsShown()[1], "up from the first row")
	page.pad.circle()
	if not onMap() then problem("cell %d: circle from the top row is not the map", cell) end
	if not bandIs(cell) then problem("cell %d: circle back to the map changed the cell", cell) end
	page.pad.cross()
	lit(rowsShown()[1], "cross again")
	page.pad.circle()
	if not onMap() then problem("cell %d: circle from the list is not the map", cell) end
	focusIs(cell, "on the map")
	if not bandIs(cell) then problem("cell %d: circle back to the map changed the cell", cell) end
	if CURSOR ~= map then problem("cell %d: Blizzard's cursor left the map", cell) end
end
local clickable, clickedAt = {}, -1
local function every()
	local st = stops()
	if #st ~= 1 or st[1] ~= page.pad.first() then problem("the page's stops for Blizzard's cursor: %d, the map among them %s", #st, tostring(st[1] == page.pad.first())) end
	page.scripts.OnShow(page)
	frames(3)
	local m = C.Map(MAP)
	for cell = 0, m.cols * m.rows - 1 do
		local col, row = cell % m.cols, math.floor(cell / m.cols)
		local map = page.pad.first()
		SELECT(map)
		-- the cursor walked onto the cell from the map's corner (with the mouse, clicked too)
		for _ = 1, 3 do page.pad.move(-m.cols, -m.rows) end
		for _ = 1, col do page.pad.move(1, 0) end
		for _ = 1, row do page.pad.move(0, 1) end
		C.CellQuestions(MAP, cell)
		if MOUSE then map.scripts.OnClick(map, "LeftButton") end
		local function visit(f)
			local q = rawget(f, "question")
			if not q then return end
			kinds[q.kind] = true
			subs[#subs + 1] = f.sub.text
			style(f, q, cell)
			focusIs(cell, "a row lit")
		end
		if MOUSE then
			-- every row hovered (its short line and tooltip) and clicked:
			-- among the frames that take a click (looked for again only once frames were made; walking
			-- every frame, textures and all, for every cell was half the test's time)
			if #FRAMES ~= clickedAt then
				clickable, clickedAt = {}, #FRAMES
				for _, f in ipairs(FRAMES) do
					if f.scripts.OnClick then clickable[#clickable + 1] = f end
				end
			end
			for _, f in ipairs(clickable) do
				if rawget(f, "question") and f.shown and f.scripts.OnEnter then
					f.scripts.OnEnter(f)
					visit(f)
					f.scripts.OnClick(f)
					f.scripts.OnLeave(f)
				end
			end
		else
			walk(cell, map, visit)
		end
		frames(1)
		for _, item in ipairs(page.pad.menu()) do SHOWN[#SHOWN + 1] = item[1] end
		local label = page.pad.squareLabel()
		if label then SHOWN[#SHOWN + 1] = label end
		-- square aims exactly while the cell's ground is not walked (its question open)
		local open = false
		for _, q in ipairs(C.CellQuestions(MAP, cell) or {}) do
			if q.kind == "ground" then open = q.open == true end
		end
		if (label ~= nil) ~= open then problem("cell %d: square offered %s, its ground open %s", cell, tostring(label), tostring(open)) end
		if label then page.pad.square() end
	end
	-- the foot's prompts out of the zoom mode and in it (a frame then ends it: the stand-in's
	-- window never has the controller's focus)
	for _ = 1, 2 do
		for _, p in ipairs(page.pad.prompts()) do
			SHOWN[#SHOWN + 1] = p[2]
			prompts[p[1]] = true
		end
		page.pad.stick()
	end
	frames(1)
	-- out to the continent and back in, and into the child zone
	for _, item in ipairs(page.pad.menu()) do
		item[2]()
		frames(1)
		for _, again in ipairs(page.pad.menu()) do SHOWN[#SHOWN + 1] = again[1] end
	end
end
every()
-- Random presses, each followed by a frame, the window holding the controller: after every one
-- the page is in one legal state (on the map, or one row lit; the zoom mode or not), Blizzard's
-- cursor on the map, and the keys and the foot's words are that state's.
local PRESSES = { "up", "down", "left", "right", "cross", "circle", "triangle", "R3", "L1", "R1" }
local STEP = { up = { 0, -1 }, down = { 0, 1 }, left = { -1, 0 }, right = { 1, 0 } }
local function legal(i, press)
	local f, n = litRow()
	local where = ("press %d (%s)"):format(i, press)
	if n > 1 then problem("%s: %d rows lit", where, n) end
	if CURSOR ~= page.pad.first() then problem("%s: Blizzard's cursor left the map", where) end
	if not (page.pad.move and page.pad.cross) then problem("%s: the d-pad or cross not the page's", where) end
	if says("PADRSTICKAXIS", "Zoom") then
		if not (page.pad.circle and says("PAD2", "Leave")) then problem("%s: the zoom mode without circle to leave it", where) end
	elseif f then
		if not (page.pad.circle and says("PAD2", "Map")) then problem("%s: a row lit without circle to the map", where) end
		if not says("PAD1", "Aim") then problem("%s: cross on a question not Aim", where) end
	else
		if page.pad.circle then problem("%s: circle held on the map (the window's close is Blizzard's)", where) end
		for _, p in ipairs(page.pad.prompts()) do
			if p[1] == "PAD2" then problem("%s: circle named on the map", where) end
		end
		if #rowsShown() > 0 and not (says("PAD1", "List") or says("PAD1", "Open")) then problem("%s: cross on the map unsaid", where) end
		if says("PAD1", "List") and #rowsShown() == 0 then problem("%s: cross named on a cell with no rows", where) end
	end
end
math.randomseed(SEED)
WINDOW = {}
page.scripts.OnShow(page)
frames(1)
for i = 1, 400 do
	local press = PRESSES[math.random(#PRESSES)]
	local pad = page.pad
	if STEP[press] then
		pad.move(STEP[press][1], STEP[press][2])
	elseif press == "cross" then
		pad.cross()
	elseif press == "circle" then
		if pad.circle then pad.circle() else
			-- the window's close, and opened again (WindowKeys puts Blizzard's cursor on the map)
			page.scripts.OnHide(page)
			page.scripts.OnShow(page)
			SELECT(pad.first())
		end
	elseif press == "triangle" then
		local items = pad.menu()
		if #items > 0 then items[math.random(#items)][2]() end
	elseif press == "R3" then
		pad.stick()
	else
		-- another tab and back
		page.scripts.OnHide(page)
		page.scripts.OnShow(page)
		SELECT(pad.first())
	end
	frames(1)
	legal(i, press)
end
WINDOW = nil
page.scripts.OnHide(page)
frames(1)
MOUSE = true
every()
HarvestDB.on = false
frames(2)
return kinds, subs, prompts
"""

# The Compendium after Explore (its marks and Explore's share the stand-in's one list of frames),
# its details at the default window's size (the critique, 2026-12-04: a 300-high pane drew no
# section, so what the page says of a vendor was never read): every view, with the controller and
# the mouse. The list holds what was seen on the player's map, in the order of its distances, then
# every other zone's heading; every entry is chosen; its details hold its sections (a vendor's
# wares under "Sells"), each row a stop the cursor walks down to the last (the ledger moving a row
# as it reaches the edge) and circle (or the d-pad's left) takes the cursor back to the entry; the map shows the
# list's things dim and the chosen one's spots lit; and no text of the page is wider than its box.
BOOK = r"""
local C = HarvestChecklist
local page = BOOKPAGE
local detail = page.pad.spot
detail.w, detail.h = 470, 398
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
local problems, views = {}, {}
local function problem(...) problems[#problems + 1] = string.format(...) end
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
local function rows()
	local out = {}
	for _, f in ipairs(FRAMES) do
		local e = rawget(f, "entry")
		if f.shown and type(e) == "table" and (e.e or e.zone or e.none or e.pick) and inBook(f) then out[#out + 1] = f end
	end
	return out
end
-- the details' stops shown, by the row index they hold
local function stops()
	local out, n = {}, 0
	for _, f in ipairs(FRAMES) do
		if f.shown and rawget(f, "index") and rawget(f, "row") and inBook(f) then out[f.index] = f n = n + 1 end
	end
	return out, n
end
-- the pins on the map: lit (a pin's full width) and dim
local function pins()
	local lit, dim = 0, 0
	for _, f in ipairs(FRAMES) do
		if f.shown and rawget(f, "atlas") and rawget(f, "cx") and rawget(f, "anchor") ~= f.parent and inBook(f) then
			if f.w == 16 then lit = lit + 1 else dim = dim + 1 end
		end
	end
	return lit, dim
end
-- no text of the page wider than its box: a line that does not wrap, at the font's width a letter
local WIDE = { GameFontNormalLarge = 9, GameFontNormalHuge = 12, GameFontNormal = 6.5 }
local function plain(t) return (t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "00")) end
local function fits(where)
	for _, f in ipairs(FRAMES) do
		if f.shown and rawget(f, "nowrap") and type(f.text) == "string" and f.text ~= "" and inBook(f) and rawget(f, "w") then
			local each = WIDE[type(f.font) == "string" and f.font or ""] or (f.font == GameFontNormalLarge and 9) or
				(f.font == GameFontNormal and 6.5) or 6
			if #plain(f.text) * each > f.w + 1 then problem("%s: %q cut: %d letters in %d", where, plain(f.text), #plain(f.text), f.w) end
		end
	end
end
local m = C.Map(MAP)
local backs = 0
-- the lit pins entry r wants: its spots (and a roaming one's patch), on the player's map (a narrow
-- pane's head has no map)
local function want(r)
	if not (r.map == MAP and detail.w >= 400) then return 0 end
	if r.e.npc then
		local placed = C.QuestionRules.Places(C.Facts(), MAP, m, r.e.npc, nil)
		return #placed.spots + (placed.patches and 1 or 0)
	end
	-- an object's points whose reaches overlap are one object (B.ObjectSpots, tested in test_book.py)
	local yd = {}
	for i, p in ipairs(r.e.points[MAP] or {}) do yd[i] = { x = p.x / 1000 * m.w, y = p.y / 1000 * m.h } end
	return #C.Book.ObjectSpots(yd, C.QuestionRules.WINDOW, C.Grid.Region)
end
-- frames until the solver has found the places it was given (bounded: a stalled queue fails)
local function settle(where)
	for _ = 1, 400 do
		if not C.BookFinding() then return end
		frames(1)
	end
	problem("%s: the list was still finding where things stand after 400 frames", where)
end
local function check(where)
	settle(where)
	local rs = rows()
	-- every thing of the view seen on the player's map is listed (a view that held some and listed
	-- none never noticed, the critique's third round)
	-- (To do: those with an item the journal alone decides, a gap or a first kill)
	local seenHere = 0
	local lk = C.BookList()
	for _, t in ipairs({ C.BookFacts().npcs, C.BookFacts().objects }) do
		for _, e in pairs(t) do
			local todo = false
			for _, t in ipairs(lk == "todo" and C.Book.Todo(e, nil, nil, nil) or {}) do
				if C.BookTodoFilter() == "all" or t.key == C.BookTodoFilter() then todo = true end
			end
			if e.maps[MAP] and C.BookHolds(e) and (lk ~= "todo" or todo) then seenHere = seenHere + 1 end
		end
	end
	local listed = 0
	for _, f in ipairs(rs) do if f.entry.e and not f.entry.name:find("^  ") then listed = listed + 1 end end
	-- (Find lists what its words match, or its picks: none of it by being here; the Zones door its zones)
	if seenHere > 0 and listed == 0 and lk ~= "find" and lk ~= "zones" then problem("%s: %d things seen here and none listed", where, seenHere) end
	-- the Zones door: a row a zone, the player's first, each holding only what was seen there
	if lk == "zones" then
		for i, f in ipairs(rs) do
			local z = f.entry
			if not (z.zone or z.none) then problem("%s: row %s is no zone", where, z.key) end
			if i > 1 and z.zone == MAP then problem("%s: the player's zone is row %d", where, i) end
			for _, e in ipairs(z.list or {}) do
				if z.zone and not e.maps[z.zone] then problem("%s: %s under %s, never seen there", where, tostring(e.npc or e.object), z.key) end
			end
		end
		ZONEROWS = (ZONEROWS or 0) + #rs
	end
	-- a fresh look lights the first thing, never a heading
	for _, f in ipairs(rs) do
		if rawget(f, "chosen") and not f.entry.e and listed > 0 and not MOUSE then
			problem("%s: the heading %s lit while things are listed", where, f.entry.key)
		end
	end
	-- nothing here: the details say so (no row stands for it: a group is never a row, the player,
	-- 2026-12-04)
	if seenHere == 0 and listed == 0 and lk ~= "find" and lk ~= "zones" then
		NONEHERE = (NONEHERE or 0) + 1
		local said
		for _, g in ipairs(FRAMES) do
			if g.shown and type(g.text) == "string" and (g.text:find("seen in", 1, true) or g.text:find("Nothing to do in", 1, true)) and inBook(g) then said = true end
		end
		if not said then problem("%s: nothing here, and the details do not say so", where) end
	end
	local last, run
	-- quest givers here are in labelled runs by what there is to do (the critique's sixth round): to
	-- hand in, to take, none to take now, quests not read; To do's everything by what to do; nearest
	-- first inside each run, and the runs in their order
	local GIVER = { handin = 1, take = 2, nothing = 3, notread = 4 }
	local TODO = {}
	for i, t in ipairs(C.Book.TODO) do TODO[t.key] = i end
	local function runOf(r)
		if lk == "giver" then return GIVER[(r.ready and "handin") or (r.offered and "take") or (r.e.read and "nothing") or "notread"] end
		if lk == "todo" then return TODO[r.todo] end
		return 0
	end
	local headed = lk == "zones" or C.BookLevel() > 0
	for _, f in ipairs(rs) do
		local r = f.entry
		if r.e then
			local k = runOf(r)
			if run and k < run then problem("%s: %s in run %d after run %d", where, r.key, k, run) end
			if k ~= run then last, run = nil, k end
			if not saw[r.key:match("^%a+:%d+")] then problem("%s: row %s for a thing no record names", where, r.key) end
			-- (Find's matches are ranked by their best field before their distance, and come from every zone)
			if not headed and lk ~= "find" then
				if not r.e.maps[MAP] then problem("%s: %s listed here, never seen on the player's map", where, r.key) end
				if last and last.dist == nil and r.dist ~= nil then problem("%s: %s placed after one not placed", where, r.key) end
				if last and last.dist and r.dist and r.dist < last.dist - 1e-9 then problem("%s: %s nearer than the row above it", where, r.key) end
				last = r
			end
			local width = #plain(r.line):gsub("[\128-\191]", "") * 6
			if width > C.BookRowRoom() then problem("%s: %s's line %q (%d px) wider than a row's %d", where, r.key, r.line, width, C.BookRowRoom()) end
			-- the game's own title says what it is, first (the critique's sixth round)
			-- (a title the game gave: a whole tooltip, not hidden)
			local told = TIPS == "whole" and not HIDE["C_TooltipInfo.GetHyperlink"]
			local title = told and r.e.npc and r.e.npc % 4 == 0 and ("Title " .. r.e.npc)
			if r.e.npc and r.line:find("Level 5", 1, true) then problem("%s: %s's line names the level line as a title", where, r.key) end
			if title and r.line:find("Level 5", 1, true) then problem("%s: %s's line names the level line as a title", where, r.key) end
			if title and not r.what and lk ~= "service" then TITLED = (TITLED or 0) + 1 end
			-- (a To do row says what to do, its title on its page)
			if title and r.line ~= "" and not r.line:find(title, 1, true) and not r.what and lk ~= "todo" and lk ~= "find" then
				-- what fits: the title is the first clause after where it stands, dropped only when it is too long to fit
				local alone = (r.line:match("^(.-) · ") or r.line) .. " · " .. title
				if #alone * 6 <= C.BookRowRoom() then problem("%s: %s's line %q lacks its title", where, r.key, r.line) end
			end
		end
	end
	for _, f in ipairs(rs) do
		local r = f.entry
		if r.e then
			if MOUSE then f.scripts.OnClick(f, "LeftButton") else SELECT(f) end
			fits(where .. ", " .. r.key)
			local lit = pins()
			if lit ~= want(r) then problem("%s: %s chosen, %d lit pins on its map, it stands at %d", where, r.key, lit, want(r)) end
			-- the page leads with the list's own section: a vendor's wares under Vendors (and under
			-- Nearby's everything, by its own kind), a trainer's lessons under Trainers (the critique's
			-- third round: a giver's quests 30 rows down); To do's page with what to do
			local own = lk == "all" and C.Book.KindOf(r.e) or lk
			local lead = lk == "todo" and "To do" or ({ vendor = r.e.vendor and "Sells", trainer = r.e.trainer and "Teaches" })[own]
			if lead then
				local said
				for _, g in ipairs(FRAMES) do if g.shown and g.text == lead and inBook(g) then said = true end end
				if not said then problem("%s: %s's %s not shown", where, r.key, lead) end
			end
			-- a giver's quests lead with what to do there (the critique's fifth round: in ID order, what
			-- to take was scattered): hand in, take, in the log, an alt's, hand-in here, turned in
			for _, sec in ipairs(LASTDOC and LASTDOC.sections or {}) do
				if sec.label == "Quests" then
					local RANK = { ["ready to hand in"] = 1, ["offered to you"] = 2, ["in your log"] = 3, ["offered to an alt"] = 4,
						["hand-in here"] = 5 }
					local was = 0
					for _, row in ipairs(sec.rows) do
						local rank = RANK[row.count] or (tostring(row.count):find("^turned in") and 6) or 0
						if rank < was then problem("%s: %s's quests out of the order of what to do: %q after a later kind", where, r.key, row.count) end
						was = rank
					end
					QUESTPAGES = (QUESTPAGES or 0) + 1
				end
				-- a zone list is shown only where there is more than one: one is the head's, a dead stop
				if sec.label == "Seen in" and #sec.rows < 2 then problem("%s: %s's Seen in holds one zone", where, r.key) end
			end
			if not MOUSE then
				-- the foot offers "Details" exactly where cross puts the cursor into the details (the
				-- critique's sixth round: 99 of 111 creature rows offered it and cross did nothing)
				local offers = false
				for _, p in ipairs(page.pad.prompts()) do if p[1] == "PAD1" and p[2] == "Details" then offers = true end end
				local _, rowsThere = stops()
				if offers ~= (rowsThere > 0) then problem("%s: %s's foot says Details %s, its page has %d rows", where, r.key, tostring(offers), rowsThere) end
				-- cross: the cursor into the details, walked down to the last row, then cross back
				f.scripts.OnClick(f, "LeftButton")
				local _, n = stops()
				if n > 0 then
					local i = CURSOR and rawget(CURSOR, "index")
					if not i then
						problem("%s: cross on %s left the cursor off the details", where, r.key)
					else
						-- down every row: the ledger moves as the cursor reaches its foot, until none is below
						local walked = 1
						for _ = 1, 200 do
							local nxt = stops()[i + 1]
							if not nxt then break end
							SELECT(nxt)
							i = rawget(CURSOR, "index")
							walked = walked + 1
						end
						for _, g in ipairs(FRAMES) do
							if g.shown and type(g.text) == "string" and g.text:find("more below") and inBook(g) then
								problem("%s: the cursor stopped at row %d of %s's details, %s", where, i, r.key, plain(g.text))
							end
						end
						if r.e.vendor and #r.e.vendor.rows >= 30 and walked < 30 then
							problem("%s: walked %d rows of %s's 30 wares", where, walked, r.key)
						end
						-- the foot names circle there, and circle (else the d-pad's left, every other entry) goes back
						local said
						for _, p in ipairs(page.pad.prompts()) do if p[1] == "PAD2" then said = true end end
						if not said then problem("%s: in %s's details the foot does not name circle", where, r.key) end
						backs = backs + 1
						if backs % 2 == 0 then
							if not page.pad.circle then problem("%s: no circle in %s's details", where, r.key) else page.pad.circle() end
						else
							page.pad.step(-1)
						end
						if CURSOR ~= f then problem("%s: %s did not go back to it from its details", where, r.key) end
						if page.pad.circle then problem("%s: circle still set back on %s's row", where, r.key) end
					end
				end
			end
		end
	end
	-- a heading carries the marks of what is under it (the critique's sixth round: 5 of 101 dots
	-- visible, the rest under closed headings): a zone's heading the dot when a thing under it has a gap
	for _, f in ipairs(rs) do
		local h = f.entry
		if h.zone and h.list then
			local any = false
			for _, e in ipairs(h.list) do
				if #C.Book.Gaps(e, e.npc and C.NpcTitle(e.npc) or nil) > 0 then any = true end
			end
			if any ~= (h.mark and true or false) then problem("%s: the heading %s's mark %s, a gap under it %s", where, h.key, tostring(h.mark), tostring(any)) end
		end
	end
	-- over a heading and back (the critique's third round: the map went dark): the heading's page is
	-- its overview, and the entry's map comes back whole
	if not MOUSE then
		local entry, heading
		for _, f in ipairs(rs) do
			if f.entry.e and not entry then entry = f end
			if not f.entry.e and not heading then heading = f end
		end
		if entry and heading then
			SELECT(entry)
			SELECT(heading)
			local shown
			for _, g in ipairs(FRAMES) do
				if g.shown and type(g.text) == "string" and g.text == heading.entry.name:gsub("^[-+] ", "") and inBook(g) then shown = true end
			end
			if not shown then problem("%s: the heading %s's page does not name it", where, heading.entry.key) end
			SELECT(entry)
			local lit = pins()
			if lit ~= want(entry.entry) then
				problem("%s: over the heading %s and back to %s, %d lit pins, it stands at %d", where, heading.entry.key, entry.entry.key, lit, want(entry.entry))
			end
		end
	end
	return #rs
end
-- the window, which has the controller's focus (the stand-in's IsFocused): a thumb is on the list
WINDOW = {}
page.shown = true
page.scripts.OnShow(page)
frames(3)
-- the three window sizes' panes with the controller (Small, the default, Large), the default with the mouse
for _, pass in ipairs({ { false, 470, 398 }, { false, 270, 218 }, { false, 690, 578 }, { true, 470, 398 } }) do
	MOUSE = pass[1]
	detail.w, detail.h = pass[2], pass[3]
	for i = 1, #C.BookModes do
		C.BookMode(i)
		frames(1)
		local where = ("%s %dx%d, list %s"):format(MOUSE and "mouse" or "controller", pass[2], pass[3], C.BookList())
		local n = check(where)
		if n == 0 then fits(where .. ", empty") end
		if n > 0 then views[C.BookList()] = true end
		page.pad.step(1)
		frames(1)
		-- stepping into a view never leaves the cursor on a hidden row (an empty view's first button
		-- still held the last view's entry)
		if not MOUSE and CURSOR and inBook(CURSOR) and not CURSOR.shown then
			problem("%s: the next view put the cursor on a hidden row", where)
		end
	end
end
-- A press never changes which rows a list holds while its head stays the same (the player,
-- 2026-12-04: a group is never a row that opens in place): every row of every list pressed (cross,
-- then back out of what it opened); a press that changed the rows under the same head fails. And
-- the Zones door's levels: cross on a zone makes the list its things under a head naming it, circle
-- comes back to the zones with the cursor on the zone it left.
MOUSE = false
detail.w, detail.h = 470, 398
local function keys()
	local out = {}
	for _, f in ipairs(rows()) do out[#out + 1] = f.entry.key end
	return table.concat(out, ",")
end
local pressed, entered = 0, 0
for i = 1, #C.BookModes do
	C.BookMode(i)
	frames(1)
	settle("press, list " .. C.BookList())
	local before, head = keys(), C.BookList() .. tostring(C.BookLevel())
	for _, f in ipairs(rows()) do
		if f.shown and f.entry and not f.entry.box then
			SELECT(f)
			local depth, z = C.BookLevel(), f.entry
			f.scripts.OnClick(f, "LeftButton")
			pressed = pressed + 1
			if C.BookLevel() > depth then
				-- a level entered: the list is the zone's things, its head naming it; circle comes back
				entered = entered + 1
				for _, g in ipairs(rows()) do
					if g.entry.e and z.zone and not g.entry.e.maps[z.zone] then problem("zone %s entered: %s listed, never seen there", z.key, g.entry.key) end
				end
				if not page.pad.circle then problem("zone %s entered: no circle back", z.key)
				else
					page.pad.circle()
					if C.BookLevel() ~= depth then problem("zone %s: circle left the level at %d", z.key, C.BookLevel()) end
					if not (CURSOR and rawget(CURSOR, "entry") and CURSOR.entry.key == z.key) then problem("zone %s: circle came back, the cursor not on it", z.key) end
				end
			elseif page.pad.circle then
				page.pad.circle()
			end
			if C.BookList() .. tostring(C.BookLevel()) == head and keys() ~= before then
				problem("list %s: a press on %s changed its rows under the same head", C.BookList(), f.entry.key)
				before = keys()
			end
		end
	end
end
if pressed == 0 then problem("no row pressed") end
if entered == 0 then problem("no zone entered") end
-- The head's map eases from one framing to the next (the player, 2026-12-04: it "jerks / steps
-- discretely"): from one thing to another of this map, at 60 frames a second, the centre and scale
-- each approach their target without passing it, the ease done within a second and its frame then
-- running nothing (no work at rest)
local E = C.BookEase
for i = 1, #C.BookModes do
	if C.BookModes[i].door == 2 and C.BookModes[i].filter == "all" then C.BookMode(i) end
end
frames(2)
settle("an ease")
local a, b
for _, f in ipairs(rows()) do
	local r = f.entry
	if r.e and r.map == MAP and r.placed and #r.placed.spots > 0 then
		if not a then a = f
		elseif not b and math.abs(r.placed.spots[1].x - a.entry.placed.spots[1].x) > 20 then b = f end
	end
end
if a and b then
	SELECT(a)
	frames(1)
	SELECT(b)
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
-- the planted world (WEST set) has things at several spots: one ease was watched
if WEST and not EASED then problem("an ease: no two things of the map with spots apart to ease between") end
-- A creature never seen before, recorded while the cursor is on the list: the cursor stays on the
-- row it lit (rows moving under it, the pointer follows its entry)
MOUSE = false
detail.w, detail.h = 470, 398
for i = 1, #C.BookModes do
	if C.BookModes[i].filter == "creature" then C.BookMode(i) end
end
frames(1)
settle("a new creature")
local function litRow()
	for _, f in ipairs(rows()) do if rawget(f, "chosen") then return f end end
end
local lit = litRow()
if lit and lit.entry.e then
	SELECT(lit)
	local key = lit.entry.key
	HARVEST_ON({ kind = "unit", via = "plate", npc = 990, level = 3, class = "normal", reaction = 2, map = MAP, x = 1, y = 1 })
	frames(3)
	settle("a new creature")
	frames(2)
	local now = litRow()
	if not (now and now.entry.key == key) then problem("a new creature moved the lit row off %s", key)
	elseif CURSOR ~= now then problem("a new creature left the cursor off %s's row", key) end
end
-- Records churning (every listed creature's, each frame): a place is solved again only for a row of
-- the view shown, at most once a draw
local rs = rows()
local creatures = 0
for _, f in ipairs(rs) do if f.entry.e and f.entry.e.npc then creatures = creatures + 1 end end
local before = C.BookSolves
for _ = 1, 10 do
	for _, f in ipairs(rows()) do
		local e = f.entry.e
		if e and e.npc then
			for _ = 1, 5 do HARVEST_ON({ kind = "unit", via = "plate", npc = e.npc, map = MAP, x = 400, y = 600, reaction = 5 }) end
		end
	end
	frames(1)
end
settle("churn")
local solves = C.BookSolves - before
CHURN = ("%d solves for %d creatures over 10 frames of 5 records each"):format(solves, creatures)
if solves > creatures * 11 then problem("churn: %s", CHURN) end
-- A live record of every creature listed while the cursor is in an entry's details (the critique's
-- second round: one record blanked the list, said nothing was seen and threw the cursor back to row
-- 1): the rows, the lit row and the cursor stay as they were, and circle still goes back.
MOUSE = false
detail.w, detail.h = 470, 398
for i = 1, #C.BookModes do
	C.BookMode(i)
	frames(1)
	local rs = rows()
	local target
	for _, f in ipairs(rs) do
		if rawget(f.entry, "e") then target = f end
	end
	if target then
		SELECT(target)
		target.scripts.OnClick(target, "LeftButton")
		local cur = CURSOR
		local function keys()
			local out = {}
			for _, f in ipairs(rows()) do out[#out + 1] = f.entry.key .. (rawget(f, "chosen") and "*" or "") end
			return table.concat(out, " ")
		end
		local before = keys()
		if rawget(cur, "index") then
			for _, f in ipairs(rows()) do
				local e = rawget(f.entry, "e")
				if e and e.npc then HARVEST_ON({ kind = "unit", via = "plate", npc = e.npc, map = MAP, x = 400, y = 600, reaction = 5 }) end
			end
			frames(3)
			-- (a thing new to the list goes after the held order: the rows before stay as they were)
			local after = keys()
			if after:sub(1, #before) ~= before or (#after > #before and after:sub(#before + 1, #before + 1) ~= " ") then
				problem("a live record moved the list: %s, was %s", after, before)
			end
			if CURSOR ~= cur then problem("a live record moved the cursor out of %s's details", target.entry.key) end
			if not page.pad.circle then problem("a live record left %s's details without circle", target.entry.key)
			else page.pad.circle() end
		end
	end
end
-- An aim at a spot lets go once the player stands within a window's reach of it, as an area's lets
-- go inside it (the critique's sixth round: a pin's aim held on its spot until square was pressed
-- again); a step short of that reach it holds
local aimedOne
for i = 1, #C.BookModes do
	C.BookMode(i)
	frames(1)
	settle("an aim")
	for _, f in ipairs(rows()) do
		local r = f.entry
		-- one whose nearest place from the player is a spot (one nearer an area apart is aimed at that area)
		if not aimedOne and r.e and r.map == MAP and r.placed and #r.placed.spots > 0 and not r.name:find("^  ")
			and C.Book.Place(r.placed, 0.4 * m.w, 0.6 * m.h) == "spot" then aimedOne = f end
	end
	if aimedOne then break end
end
if aimedOne then
	local r = aimedOne.entry
	SELECT(aimedOne)
	page.pad.square()
	local key = (r.e.npc and "npc:" .. r.e.npc) or "object:" .. r.e.object
	if not WC.Aim.Holds("compendium", key) then problem("square on %s aimed at nothing", r.key) end
	local s = r.placed.spots[1]
	local was = C_Map.GetPlayerMapPosition
	local function stand(dx)
		C_Map.GetPlayerMapPosition = function(map) if map == MAP then return { x = (s.x + dx) / m.w, y = s.y / m.h } end end
		frames(2)
	end
	stand(C.QuestionRules.WINDOW + 3)
	if not WC.Aim.Holds("compendium", key) then problem("the aim at %s let go %d yd off its spot", r.key, C.QuestionRules.WINDOW + 3) end
	stand(C.QuestionRules.WINDOW - 3)
	if WC.Aim.Holds("compendium", key) then problem("the aim at %s held with the player %d yd from its spot", r.key, C.QuestionRules.WINDOW - 3) end
	C_Map.GetPlayerMapPosition = was
	WC.Aim.Release("compendium")
	frames(2)
elseif WEST then
	-- the planted world (WEST set) has spots: creature 1, spoken to
	problem("no spot to aim at")
end
-- Find: typed through a stand-in of Simple Controller: Keyboard (its Edit opens on our box, the
-- words written into it, its close calling finish), at every size; without the keyboard addon the
-- search row says why and cross types nothing; with the mouse, Escape clears. Each entry indexed is
-- found by the first word of its name (and that word's first two letters); every row listed is a
-- match, in Find.lua's order; the cursor stays on the search row while typing. The quick picks:
-- each opens on exactly what answers it, its heading counting them.
do
	local FX, F = C.BookFind, C.Find
	WINDOW = CreateFrame("Frame") -- a frame: the box takes its scale and strata
	local findMode
	for i = 1, #C.BookModes do if C.BookModes[i].door == 1 then findMode = i end end
	local function searchRow()
		for _, f in ipairs(FRAMES) do
			local e = rawget(f, "entry")
			if f.shown and type(e) == "table" and e.box and inBook(f) then return f end
		end
	end
	local function listedRows()
		local out = {}
		for _, f in ipairs(FRAMES) do
			local e = rawget(f, "entry")
			if f.shown and type(e) == "table" and e.e and inBook(f) then out[#out + 1] = f end
		end
		table.sort(out, function(a, b) return (rawget(a, "oy") or 0) > (rawget(b, "oy") or 0) end)
		return out
	end
	local function type_(text)
		FX.box:SetText(text)
		FX.box.scripts.OnTextChanged(FX.box)
		frames(1)
	end
	MOUSE = false
	local typedAt = 0
	local worded = false
	for _, ent in pairs(FX.ix.entries) do if ent.texts[1] then worded = true end end
	for _, size in ipairs({ { 470, 398 }, { 270, 218 }, { 690, 578 } }) do
		detail.w, detail.h = size[1], size[2]
		SimpleControllerKeyboard = nil
		C.BookMode(findMode)
		frames(1)
		settle("find")
		local where = ("find %dx%d"):format(size[1], size[2])
		local b = searchRow()
		if not b then problem("%s: no search row", where) break end
		SELECT(b)
		for _, p in ipairs(page.pad.prompts()) do
			if p[1] == "PAD1" then problem("%s, no keyboard: the foot offers %s on the search row", where, p[2]) end
		end
		b.scripts.OnClick(b, "LeftButton")
		frames(1)
		if FX.typing then problem("%s, no keyboard: cross typed", where) end
		local said
		for _, g in ipairs(FRAMES) do
			if g.shown and type(g.text) == "string" and g.text:find("needs Simple Controller: Keyboard", 1, true) and inBook(g) then said = true end
		end
		if not said then problem("%s, no keyboard: the search row does not say why it cannot type", where) end
		-- the keyboard
		local edited, finish
		SimpleControllerKeyboard = { Edit = function(box, fn) edited, finish = box, fn end }
		frames(1)
		b = searchRow()
		SELECT(b)
		b.scripts.OnClick(b, "LeftButton")
		frames(1)
		if edited ~= FX.box then problem("%s: the keyboard did not open on the search box", where) end
		local tried = 0
		for key, ent in pairs(FX.ix.entries) do
			-- its name, else (a creature the game has not named yet) the first of its other fields'
			local name
			for _, t in ipairs(ent.texts) do if t.field == "name" and not name then name = t end end
			name = name or ent.texts[1]
			if name and tried < (size[1] == 470 and 40 or 6) then
				tried = tried + 1
				for _, q in ipairs({ name.words[1], name.words[1]:sub(1, 2) }) do
					type_(q)
					typedAt = typedAt + 1
					if not FX.hits[key] then problem("%s: %s not found by %q (its name %q)", where, key, q, name.text) end
					if CURSOR ~= searchRow() then problem("%s: typing %q moved the cursor off the search row (to %s)", where, q, tostring(CURSOR and rawget(CURSOR, "entry") and CURSOR.entry.key)) end
					-- every row a match, in the order Find.lua ranks
					local rs, prev = listedRows(), nil
					local n = 0
					for _, f in ipairs(rs) do
						local r = f.entry
						n = n + 1
						if not FX.hits[(r.e.npc and "npc:" .. r.e.npc) or "object:" .. r.e.object] then problem("%s: %s listed for %q, no match", where, r.key, q) end
						if prev and F.Before(r, prev) then problem("%s: for %q, %s listed after %s, ranked before it", where, q, r.key, prev.key) end
						prev = r
					end
					if n ~= FX.n then problem("%s: %q matched %d, %d listed", where, q, FX.n, n) end
					fits(where .. ", " .. q)
				end
			end
		end
		-- no entry has a word (every creature unnamed by the game, none with a title, service or
		-- zone): a word typed lists nothing, and the list's head says no match
		if not worded then
			type_("zz")
			typedAt = typedAt + 1
			if FX.n ~= 0 or #listedRows() ~= 0 then problem("%s: %q matched in an index of no words", where, "zz") end
			local said
			for _, g in ipairs(FRAMES) do
				if g.shown and type(g.text) == "string" and g.text:find("Find: 0 matches", 1, true) and inBook(g) then said = true end
			end
			if not said then problem("%s: no word indexed, %q typed, and the head does not say Find: 0 matches", where, "zz") end
		end
		-- the keyboard closes: the words kept, the box gone
		local kept = FX.query
		if finish then finish() end
		frames(1)
		if FX.typing or FX.query ~= kept or FX.box.shown then problem("%s: closing the keyboard lost the words or left the box", where) end
		-- the menu clears them
		local menu = page.pad.menu()
		if kept ~= "" and #menu ~= 1 then problem("%s: no Clear in the menu with words held", where) end
		if menu[1] then menu[1][2]() frames(1) end
		if FX.query ~= "" then problem("%s: the menu's Clear left %q", where, FX.query) end
	end
	if typedAt == 0 and next(FX.ix.entries) then problem("find: nothing typed") end
	-- the mouse: a click on the search row focuses the box; Escape clears the words
	MOUSE = true
	detail.w, detail.h = 470, 398
	frames(1)
	local b = searchRow()
	if b then
		b.scripts.OnClick(b, "LeftButton")
		if not FX.typing then problem("find, mouse: a click on the search row did not type") end
		type_("a")
		FX.box.scripts.OnEscapePressed(FX.box)
		frames(1)
		if FX.typing or FX.query ~= "" then problem("find, mouse: Escape left %q", FX.query) end
	end
	MOUSE = false
	-- the quick picks: each a set cross enters, listing exactly what answers it under a head naming
	-- it; circle comes back to the picks, the cursor on the one it left
	frames(1)
	for _, p in ipairs(FX.PICKS) do
		local head
		for _, f in ipairs(FRAMES) do
			local e = rawget(f, "entry")
			if f.shown and type(e) == "table" and e.pick == p.key and inBook(f) then head = f end
		end
		local want = {}
		local n = 0
		for _, t in ipairs({ C.BookFacts().npcs, C.BookFacts().objects }) do
			for _, e in pairs(t) do
				if FX.answers(e, p) then want[(e.npc and "npc:" .. e.npc) or "object:" .. e.object] = true n = n + 1 end
			end
		end
		if not head then
			if p.key ~= "unkind" or n > 0 then problem("find: no %s pick", p.key) end
		else
			if head.entry.n ~= n then problem("find: the %s pick counts %d, %d answer it", p.key, head.entry.n, n) end
			local key = head.entry.key
			SELECT(head)
			head.scripts.OnClick(head, "LeftButton")
			frames(1)
			if C.BookLevel() ~= 1 then problem("find: the %s pick entered no level", p.key) end
			local got = 0
			for _, f in ipairs(listedRows()) do
				local r = f.entry
				if r.e then
					got = got + 1
					if not want[(r.e.npc and "npc:" .. r.e.npc) or "object:" .. r.e.object] then problem("find: %s under the %s pick", r.key, p.key) end
				elseif r.box or r.pick then problem("find: the %s pick's list holds %s", p.key, r.key)
				end
			end
			if got ~= n then problem("find: the %s pick listed %d, %d answer it", p.key, got, n) end
			if n > 0 then PICKED = (PICKED or 0) + 1 end
			fits("find, pick " .. p.key)
			if not page.pad.circle then problem("find: no circle back from the %s pick", p.key)
			else
				page.pad.circle()
				frames(1)
				if C.BookLevel() ~= 0 then problem("find: circle left the %s pick's level at %d", p.key, C.BookLevel()) end
				if not (CURSOR and rawget(CURSOR, "entry") and CURSOR.entry.key == key) then problem("find: back from the %s pick, the cursor not on it", p.key) end
			end
		end
	end
	-- the planted world (WEST set) has a banker: its pick held it
	if WEST and not PICKED then problem("find: no pick held anything") end
	SimpleControllerKeyboard = nil
end
page.shown = false
WINDOW = nil
return problems, views
"""


def journal(lua, M, rnd):
    """A random journal (test_checklist's sessions) as HarvestDB's chunks, and the database."""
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
    """A journal and database built to hold every kind of question the test requires, so its
    coverage never rests on luck: the character (c1, a level 10 orc warrior) read creature 1's
    list before its quests were on record, then turned quest 1 in (quest 2, which creature 1
    gives after it, is possible now and no list read covers it: "now"); quest 3 is ready in the
    log and creature 3 takes it ("handin"; creature 3 never read: "offers"); creature 2's list
    showed quest 5, which the database lacks ("quest"); creature 4 sells ("sells"); creature 6
    could be attacked ("drops"; 3, friendly, could not: none of it); creature 50 was seen and is in
    no database (new); creature 2 is a banker too (the Compendium's services); creature 8 sells 30
    wares, more than the Compendium's details hold at once (they scroll). Each was seen on the map (the database puts nothing there): 1 and 2 spoken
    to, the others sighted. The database's spawns (0-100 of the map): 3 has one within the plates'
    reach of where its plate showed (it stands there) and one far off; 4 has two within it (it
    stands nowhere said). Creature 9 is a trainer seen only on the neighbouring map, its lessons read
    with a filter on: the Trainers view holds nothing here and one zone's heading, which carries its
    dot; creature 12 is friendly, titled (the stand-in's tooltip: every fourth) and never spoken to."""
    head = {"kind": "session", "time": 1000, "schema": tc.SCHEMA, "character": "c1", "class": 1, "race": 2, "faction": "Horde",
            "level": 10, "nameplateMaxDistance": "45", "nameplateShowFriendlyNpcs": "1", "nameplateShowEnemies": "1", "nameplateShowEnemyMinus": "1", "nameplateShowAll": "1"}
    def sighted(n, x, y, reaction=5, attack=False):
        return {"kind": "unit", "via": "plate", "npc": n, "level": 5, "class": "normal", "reaction": reaction, "map": MAP, "x": x, "y": y,
                "attack": attack}
    recs = [
        {"kind": "dialog", "what": "gossip", "src": "npc", "id": 1, "map": MAP, "x": 300, "y": 300},
        {"kind": "dialog", "what": "gossip", "src": "npc", "id": 2, "map": MAP, "x": 700, "y": 300},
        {"kind": "dialog", "what": "banker", "src": "npc", "id": 2, "map": MAP, "x": 700, "y": 300},
        sighted(3, 300, 700), sighted(4, 700, 700), sighted(6, 150, 500, reaction=2, attack=True),
        {"kind": "offer", "src": "npc", "id": 1, "window": "gossip", "rows": []},
        {"kind": "done", "base": True, "add": "1"},
        {"kind": "log", "rows": [{"quest": 3, "state": "ready"}]},
        {"kind": "offer", "src": "npc", "id": 2, "window": "gossip", "rows": [{"quest": 5, "state": "offer"}]},
        # creature 2's page holds a quest of each kind out of ID order: 1 turned in there, 3 ready
        # in the log and shown ready in its list, 5 to take (what to do comes first)
        {"kind": "handin", "src": "npc", "id": 2, "quest": 1},
        {"kind": "offer", "src": "npc", "id": 2, "window": "quest", "rows": [{"quest": 3, "state": "ready"}]},
        {"kind": "unit", "via": "plate", "npc": 50, "level": 5, "class": "normal", "reaction": 5, "map": MAP, "x": 500, "y": 500},
        {"kind": "at", "map": MAP, "x": 500, "y": 500},
        {"kind": "dialog", "what": "merchant", "src": "npc", "id": 8, "map": MAP, "x": 520, "y": 520},
        {"kind": "vendor", "npc": 8, "map": MAP, "x": 520, "y": 520, "reaction": 5,
         "rows": [{"item": 200 + i, "price": 5 + i, "stack": 1, "stock": -1, "usable": True} for i in range(30)]},
        # creature 7, two lives seen over times that overlap, each within every interaction
        # distance of two places 38 yd apart: it moved (where it roams), at least 2 seen at once
        {"kind": "life", "life": 1, "npc": 7, "guid": "Creature-0-1-1-1-7-000000000A"},
        {"kind": "life", "life": 2, "npc": 7, "guid": "Creature-0-1-1-1-7-000000000B"},
        sighted(7, 250, 300, reaction=2, attack=True),
        {"kind": "trainer", "npc": 9, "map": 77, "x": 500, "y": 500, "filtered": True, "reaction": 5,
         "rows": [{"spell": 900, "cost": 10, "level": 5, "state": "available"}]},
        sighted(12, 450, 450),
    ] + [{"kind": "edge", "edge": "near", "npc": 7, "life": life, "near": 15, "dead": False, "loading": False, "map": MAP,
          "x": x, "y": y, "ms": 0} for life, x, y in ((1, 200, 200), (2, 200, 400), (1, 300, 200), (2, 300, 400))]
    lines = [M.Line(tc.to_lua(lua, head), 0)] + [M.Line(tc.to_lua(lua, r), 1 + i) for i, r in enumerate(recs)]
    quests = {1: {"title": "Q1", "start": {"npc": [1]}, "end": {"npc": [1]}},
              2: {"title": "Q2", "all": [1], "start": {"npc": [1]}, "end": {"npc": [1]}},
              3: {"title": "Q3", "start": {"npc": [5]}, "end": {"npc": [3]}}}
    roles = {n: [] for n in range(1, 9)}
    roles[4] = ["vendor"]
    spawns = {3: [(31, 71), (80, 10)], 4: [(70, 72), (72, 70)]}
    return ["\n".join(lines)], 1000 + len(recs) + 10, quests, roles, spawns


# The Compendium opened first in a session, before Explore has read the journal (the critique's
# fourth round: its first look took an order on an empty book, and a place solved outside the
# queue left five views "finding" for good): the window built as the game builds it, and the
# Compendium's walk below at once.
FIRST = r"""
local page0 = CreateFrame("Frame")
page0.shown = false
SHOWN[#SHOWN + 1] = TAB.name
TAB.build(page0)
BOOKPAGE = CreateFrame("Frame")
BOOKPAGE.shown = false
SHOWN[#SHOWN + 1] = TABS[2].name
TABS[2].build(BOOKPAGE)
-- the list's scroll as the game lays it (the list 250 wide, less the cut's sides and its bar)
HarvestChecklist.BookScroll.w = 226
BUILT = true
"""


# The Loot tab on a stand-in of its data (WowCompanion_Loot's LootData), every view walked: a
# press on a row never changes which rows its list holds under the same head (the player,
# 2026-12-04: no group is a row that opens in place); Zones and Materials are levels (cross in,
# the head naming the set, circle back with the cursor on it); Gather and Fishing one list with
# labels over their runs, every row a thing.
LOOT_DATA = r"""
local function mob(id, name, maps)
	return { id = id, name = name, worth = id, kills = 3, corpses = 3, last = nil,
		sections = { { coin = 5, drops = {}, times = 3, worth = 5, label = "Corpses" } }, m = { m = maps, p = {} } }
end
local mobs = { mob(1, "Boar", { [MAP] = 2, [NEIGHBOUR] = 1 }), mob(2, "Wolf", { [MAP] = 1 }), mob(3, "Crab", { [NEIGHBOUR] = 4 }) }
WowCompanionLootDB = { nodes = { [11] = { kind = "herb", n = 2, c = 0 }, [12] = { kind = "herb", n = 1 }, [13] = { kind = "mine", n = 4 } },
	fish = { [MAP] = { [0] = { n = 3 }, [21] = { n = 1 } }, [NEIGHBOUR] = { [0] = { n = 2 } } } }
UnitLevel = UnitLevel or function() return 20 end
time = time or os.time
WC.LootData = { Mobs = function() return mobs end, Money = function(c) return tostring(math.floor(c)) .. "c" end,
	Day = function() return "Dec 3" end, ZoneName = function(map) return "Zone " .. map end, Codex = function() return nil end,
	Sources = function() return { [101] = { { mob = mobs[1], n = 1, of = 3 } } } end, Price = function() return 7 end,
	Drops = function() return {}, 0 end, Grind = function() return {} end,
	MaterialIDs = function() return { cloth = { 101, 102 }, leather = { 103 } } end,
	MATERIALS = { { "cloth", "Cloth" }, { "leather", "Leather" } }, Changed = function() end, NewSession = function() end }
"""
LOOT = r"""
local problems = {}
local function problem(...) problems[#problems + 1] = string.format(...) end
local tab
for _, t in ipairs(TABS) do if t.name == "Loot" then tab = t end end
if not tab then return { "no Loot tab" } end
-- built as the game builds every tab, with the window
BUILT = false
local page = CreateFrame("Frame")
tab.build(page)
BUILT = true
page.pad.spot.w, page.pad.spot.h = 470, 398
page.shown = true
BOOKPAGE = page -- the stand-in's AimPage aims at the shown page's first
local function frames(n)
	for _ = 1, n do
		local due = TIMERS
		TIMERS = {}
		for _, fn in ipairs(due) do fn() end
	end
end
page.scripts.OnShow(page)
frames(2)
local function inPage(f)
	local up = f
	while up do
		if up == page then return true end
		up = rawget(up, "parent")
	end
end
local function rows()
	local out = {}
	for _, f in ipairs(FRAMES) do
		if f.shown and type(rawget(f, "entry")) == "table" and rawget(f.entry, "key") and inPage(f) then out[#out + 1] = f end
	end
	return out
end
local function keys()
	local out = {}
	for _, f in ipairs(rows()) do out[#out + 1] = f.entry.key end
	return table.concat(out, ",")
end
local function shownText(text)
	for _, g in ipairs(FRAMES) do
		if g.shown and g.text == text and inPage(g) then return true end
	end
end
local entered, labels = 0, 0
for v = 1, 8 do
	frames(2)
	local before = keys()
	for _, f in ipairs(rows()) do
		local node = f.entry
		if f.shown and node.name:find("^[-+ ]") then problem("view %d: %s's name %q marks it as a fold", v, node.key, node.name) end
		if node.label then labels = labels + 1 end
		SELECT(f)
		f.scripts.OnClick(f, "LeftButton")
		frames(2)
		if node.kids then
			entered = entered + 1
			if not shownText(node.name) then problem("view %d: %s entered, the head does not name it", v, node.key) end
			for _, g in ipairs(rows()) do
				if g.entry.kids then problem("view %d: %s entered, its list holds the set %s", v, node.key, g.entry.key) end
			end
			if not page.pad.circle then problem("view %d: %s entered, no circle back", v, node.key)
			else
				page.pad.circle()
				frames(2)
				if not (CURSOR and rawget(CURSOR, "entry") and CURSOR.entry.key == node.key) then problem("view %d: back from %s, the cursor not on it", v, node.key) end
				if page.pad.circle then problem("view %d: back from %s, circle still set", v, node.key) end
			end
		end
		if keys() ~= before then problem("view %d: a press on %s changed the rows under the same head", v, node.key) before = keys() end
	end
	page.pad.step(1)
end
if entered < 4 then problem("only %d sets entered (Zones' two, Materials' two)", entered) end
if labels < 4 then problem("only %d labelled runs (Gather's two kinds, Fishing's two zones)", labels) end
return problems
"""


def world(seed, plant=False, first=False):
    rnd = random.Random(seed)
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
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
    child = re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine)
    lua.execute(child.group(0))
    lua.execute(open(os.path.join(CORE, "Style.lua"), encoding="utf-8").read())
    # the last doc a ledger drew, for the checks of what a page says in what order
    lua.execute("""local made = WC.Style.Ledger
WC.Style.Ledger = function(...)
	local l = made(...)
	local draw = l.Draw
	l.Draw = function(self, doc, ...) LASTDOC = doc return draw(self, doc, ...) end
	return l
end""")
    lua.execute(open(os.path.join(CORE, "Aim.lua"), encoding="utf-8").read())
    M = lua.execute(open(os.path.join(ROOT, "addon", "Harvest", "Model.lua"), encoding="utf-8").read())
    if plant:
        chunks, now, quests, roles, spawns = planted(lua, M)
        # walking maps: ground everywhere, the game putting MAP's west on a neighbouring map
        g.WEST = WEST
        lua.execute(r"""Polestar_NavEngine = {
            Ground = function(inst, x, y)
                local C, T = 64, HarvestChecklist.Grid.TILE
                return string.rep("\1", C * C), x - T / 2, y - T / 2, T / C, C, string.rep("\0", C * C)
            end,
            Reach = function() return { Step = function() return true end } end }""")
    else:
        chunks, now = journal(lua, M, rnd)
        quests, roles, spawns = None, None, {}
        if rnd.random() < 0.7:
            quests = {q: tc.random_quest(rnd, q, list(range(1, 10))) for q in range(1, 10) if rnd.random() < 0.85}
            for q in quests:
                for key in ("start", "end"):
                    quests[q].setdefault(key, {"npc": rnd.sample(range(1, 9), rnd.choice([0, 1, 2]))})
    g.NOW = now
    g.HarvestDB = lua.table_from({"on": True, "seq": len(chunks), "chunks": lua.table_from({i + 1: c for i, c in enumerate(chunks)})})
    g.HarvestCharacterDB = lua.table_from({"id": "c1"})
    # WoW Companion: Pins, present with nothing in it: the aim's button is offered (its words drawn)
    g.WCPins = lua.table()
    if quests is not None:
        def to_codex(q):
            c = quests[q]
            return tc.to_lua(lua, {"title": c.get("title"), "level": c.get("level"), "minLevel": c.get("min"), "faction": c.get("side"),
                                   "pre": c.get("all"), "preAny": c.get("any"), "closedBy": c.get("closedBy"), "parent": c.get("parent"),
                                   "skill": c.get("skill"), "skillRank": c.get("rank"), "repeatable": c.get("repeatable"),
                                   "start": c["start"], "end": c["end"]})

        def npc(n):
            return tc.to_lua(lua, {"roles": roles[n] if roles else rnd.choice([[], ["vendor"], ["trainer:164"]]),
                                   "spawns": [{"map": MAP, "x": x, "y": y} for x, y in spawns.get(n, [])]})

        def each(kind, fn):
            for i in (sorted(quests) if kind == "quest" else range(1, 9) if kind == "npc" else []):
                fn(i)
        g.Polestar = lua.table_from({"Codex": lua.table_from({
            "Load": lambda: True, "Each": each, "Quest": lambda q: to_codex(q) if q in quests else None,
            "Npc": npc, "Object": lambda o: None})})
    for name in FILES:
        text = open(os.path.join(ADDON, name), encoding="utf-8").read()
        if name == "Grid.lua":
            lua.execute("HarvestChecklist = HarvestChecklist or {}")
        lua.execute(text)
    if first:
        lua.execute(FIRST)
        book_problems, book_views = lua.execute(BOOK)
        uniq = lua.eval("""function()
            local seen, out = {}, {}
            for _, t in ipairs(SHOWN) do
                if not seen[t] then seen[t] = true out[#out + 1] = t end
            end
            return out
        end""")()
        return (list(uniq.values()), set(), [], {"PADLSTICKAXIS", "PADRSTICK"}, 0,
                ["compendium, opened first: " + p for p in book_problems.values()], False, 0, 0, set(book_views.keys()), len(uniq))
    kinds, subs, prompts = lua.execute(DRAW)
    problems = list(g.PINPROBLEMS.values())
    problems.extend(contrast(lua))
    if plant:
        # what drops is asked of a creature the player could attack, and where a sighted one stands
        things = {}
        for t in lua.eval("HarvestChecklist.Things(MAP)").values():
            things.setdefault(t.npc, []).append(t)
        asks = lambda n: {q.kind for t in things.get(n, []) for q in t.questions.values()}
        if "drops" not in asks(6):
            problems.append("creature 6, which the player could attack, is not asked what it drops: %s" % sorted(asks(6)))
        if "drops" in asks(3):
            problems.append("creature 3, which the player could not attack, is asked what it drops")
        at3 = [(t.kind, t.x, t.y) for t in things.get(3, [])]
        if at3 != [("spot", 0.31 * W, 0.71 * H)]:
            problems.append("creature 3 stands at %s, not on its one spawn in the plates' reach" % at3)
        at4 = [t.kind for t in things.get(4, [])]
        if at4 != ["area"]:
            problems.append("creature 4, with two spawns in the plates' reach, is not one area: %s" % at4)
        at7 = sorted(t.kind for t in things.get(7, []))
        if at7 != ["area", "roams"]:
            problems.append("creature 7, which moved, is %s, not where it roams and its sighting's area" % at7)
        moves = [q for q in things[7][0].questions.values() if q.kind == "moves"] if 7 in things else []
        if len(moves) != 1 or moves[0].atLeast != 2:
            problems.append("creature 7's two lives seen at once: its moves fact says %s" % [q.answer for q in moves])
        if not g.ROAMS:
            problems.append("creature 7's roaming patches were never drawn")
        # a cell whose ground the game puts on the neighbouring map is that map's, asked nothing
        if not any("Test Neighbour's ground" in str(t) for t in g.SHOWN.values()):
            problems.append("no cell said its ground is Test Neighbour's")
        away = lua.eval("HarvestChecklist.Elsewhere(MAP)")
        cols = int(lua.eval("HarvestChecklist.Map(MAP).cols"))
        cs = float(lua.eval("HarvestChecklist.Grid.CELL"))
        # a cell is the neighbour's exactly when no walking-map cell whose middle is MAP's overlaps
        # it: every cell a walking-map cell's side (SAMPLE) west of the edge, none past it
        off = lua.eval("HarvestChecklist.Off(MAP)")
        for cell in range(cols * int(lua.eval("HarvestChecklist.Map(MAP).rows"))):
            east = ((cell % cols) + 1) * cs
            kind = off[cell]
            if east <= WEST * W - SAMPLE and (kind != "elsewhere" or away[cell] != 77):
                problems.append("cell %d, west of the neighbour's edge, is %s (%s)" % (cell, kind, away[cell]))
            if kind == "elsewhere" and east > WEST * W + SAMPLE:
                problems.append("cell %d, east of the neighbour's edge, is the neighbour's" % cell)
        if not any(k == "elsewhere" for k in lua.eval("HarvestChecklist.Off(MAP)").values()):
            problems.append("no cell is the neighbour's")
    # the Compendium last: its test feeds live records, which change what Explore's things are
    book_problems, book_views = lua.execute(BOOK)
    problems.extend("compendium: " + p for p in book_problems.values())
    if plant:
        lua.execute(LOOT_DATA)
        lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Loot", "LootTab.lua"), encoding="utf-8").read())
        problems.extend("loot: " + p for p in lua.execute(LOOT).values())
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
    return (list(uniq.values()), {k for k in kinds.keys()}, list(subs.values()), set(prompts.keys()),
            int(g.PINS), problems, bool(g.PANNED), int(g.NEWS), int(g.FOCUSED), set(book_views.keys()), int(count))


# The maps' palette (MapArt.LOOK) held to floors: the player could not read what the maps
# expressed in Orgrimmar at the old values (2026-12-04: fog 0.45, areas 0.22, roaming patches 0.16,
# their edge 0.8, the other things' areas 0.07, dim pins 0.55 at 10 px), so none may drift
# faint again: each alpha (the colour's fourth) or size at least this
FLOORS = {"fog": 0.55, "area": 0.33, "faint": 0.15, "roam": 0.28, "roamEdge": 0.95}
SIZE_FLOORS = {"dimAlpha": 0.85, "dimSize": 12, "arrow": 20}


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


def main():
    worlds = int(sys.argv[1]) if len(sys.argv) > 1 else 40
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(1 << 30)
    rnd = random.Random(seed)
    problems, kinds, texts = [], set(), 0
    # the AddOns list shows the .toc's title and notes
    toc = open(os.path.join(ADDON, "Harvest_Checklist.toc"), encoding="utf-8").read()
    for line in re.findall(r"(?m)^## (?:Title|Notes): (.*)$", toc):
        m = BANNED.search(line)
        if m:
            problems.append("the AddOns list shows %r: %s" % (m.group(0), line))
    drawn, panned, news, focused, listed = 0, 0, 0, 0, set()
    # the first world is planted with every required kind; the rest are random. Each world is its
    # own Lua state, so they are drawn side by side (a few processes: the test is minutes otherwise)
    jobs = [(rnd.randrange(1 << 30), i == 0) for i in range(worlds)]
    # and the planted world again, the Compendium opened before Explore read its journal
    jobs.append((jobs[0][0], True, True))
    # and worlds that once failed, kept: 601491366 (seed 197766751's world 25) names none of its
    # creatures, so its index holds no name to type
    jobs.append((601491366, False))
    with multiprocessing.Pool(max(1, min(4, (os.cpu_count() or 2) - 1))) as pool:
        results = pool.starmap(world, jobs)
    for i, result in enumerate(results):
        shown, k, subs, prompts, pins, pin_problems, moved, n, fo, bv, count = result
        listed |= bv
        news += n
        focused += fo
        kinds |= k
        texts += count
        drawn += pins
        panned += moved
        problems.extend("world %d: %s" % (i, p) for p in pin_problems)
        for text in shown:
            m = BANNED.search(text) or WORDY.search(text)
            if m:
                problems.append("world %d shows %r: %s" % (i, m.group(0), text))
        for sub in subs:
            if len(sub) > SHORT:
                problems.append("world %d: a row's short line of %d characters: %s" % (i, len(sub), sub))
        if "PADLSTICKAXIS" not in prompts or "PADRSTICK" not in prompts:
            problems.append("world %d: the zoom's keys not in the window's foot: %s" % (i, sorted(prompts)))
    if not drawn:
        problems.append("no pin was drawn in %d worlds" % worlds)
    if not news:
        problems.append("no creature new to the database was drawn in %d worlds" % worlds)
    if not panned:
        problems.append("the view never panned in %d worlds" % worlds)
    if not focused:
        problems.append("no lit row showed its creature's areas in %d worlds" % worlds)
    for want in ("all", "vendor", "trainer", "giver", "service", "creature", "object", "todo"):
        if want not in listed:
            problems.append("the Compendium's %s list never held a row in %d worlds" % (want, worlds))
    for want in ("offers", "now", "handin", "quest", "ground", "sells", "drops", "moves"):
        if want not in kinds:
            problems.append("no %s question was drawn in %d worlds" % (want, worlds))
    for p in problems[:15]:
        print("FAIL", p)
    print("%d worlds, seed %d: %d texts and %d pins drawn, %d views panned, %s" % (worlds, seed, texts, drawn, panned, "ok" if not problems else "%d problems" % len(problems)))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
