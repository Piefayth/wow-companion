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
controller and with the mouse every cell is chosen, its answered row opened, every question's
row drawn and hovered (its short line, and its tooltip: why it is asked, the lists it read), the
menu read (out to the continent and into the child zone, each drawn), the zoom mode's prompts
drawn, and the Record notice shown; the AddOns list's title and notes are read from the .toc. No
text shown may hold those words, and every kind of question must have been drawn across the
worlds: the first world is planted (planted()) to hold each kind, a creature new to the database,
pins and a pan, so that holds by construction for every seed; the rest are random. The map's pins are drawn, with the whole zone in view and then zoomed in with the right
stick and panned with the left: every pin stands exactly on the spot of a thing with open
questions (C.Things: its spawn, else its cell's middle), its spot in the view, no frame round it
clipping it (never cut by the view's edge); no two pins nearer than a pin's width (PIN), and
every thing with open questions a pin's width inside the view within a pin's width of one; the
pins over the part two views share the same in both (a pan moves none). No frame is made with a parent once the tab is
built (WC.ChildFrame).
With the controller, each cell is walked as Blizzard's cursor walks it, by the rows' own jump
overrides: cross on the map puts the cursor on the first row; down reaches every row shown and
stops at the last, cross on the answered row opens them and they are reached too; up from the
first row is the map; left and right go nowhere, so no row leads the cursor out to the window's
tabs (cross there opened the Chat tab, 2026-12-02). A redraw that hides the cursor's row puts the
cursor on a row shown. The map's keys (the d-pad, cross's Choose) answer only while Blizzard's
cursor is on the map (they once answered with it on the Explore tab, where cross pressed the
tab); on a row circle goes back to the map, and the foot says so. What only the database expects is greyed (its icon desaturated) and listed
after what Harvest saw; a creature Harvest saw that the database lacks is marked new, and only it.

"""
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
FILES = ["Grid.lua", "Records.lua", "Sources.lua", "Checklist.lua", "QuestionRules.lua", "Questions.lua", "Window.lua"]
BANNED = re.compile(r"\b(complete|completed|done|finished)\b", re.I)
WORDY = re.compile(r"not on this map|\bagain\b|\.\.\.|\u2026|questions in this zone|\d+ open, \d+ answered", re.I)
SHORT = 40  # a row's short line, at most
MAP, W, H = 7, 380.0, 260.0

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
	GetText = function(s) return s.text end,
	SetText = function(s, t)
		s.text = t
		if type(t) == "string" and t ~= "" then SHOWN[#SHOWN + 1] = t end
	end,
	GetTextColor = function() return 1, 1, 1 end,
	GetTop = function() return 300 end, GetBottom = function() return 0 end, GetLeft = function() return 0 end,
	IsVisible = function(s) return s.shown end, IsShown = function(s) return s.shown end,
	Show = function(s) s.shown = true end, Hide = function(s) s.shown = false end,
	SetShown = function(s, v) s.shown = v and true or false end,
	IsMouseOver = function() return false end,
	SetClipsChildren = function(s, on) s.clips = on end,
	SetDesaturated = function(s, on) s.desat = on and true or false end,
	SetAtlas = function(s, name) s.atlas = name end,
	SetColorTexture = function(s) s.atlas = nil end,
	SetPoint = function(s, point, rel, _, x, y)
		if type(rel) == "table" then s.anchor = rel end
		if point == "CENTER" and type(x) == "number" then s.cx, s.cy = x, y end
		if point == "TOPLEFT" and type(x) == "number" then s.ox, s.oy = x, y end
	end,
	AddLine = function(_, t) if type(t) == "string" and t ~= "" then SHOWN[#SHOWN + 1] = t end end,
	GetParent = function(s) return s.parent end, SetParent = function(s, p) s.parent = p end,
	CreateTexture = function(s) return region(s) end, CreateFontString = function(s) return region(s) end,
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
Region.__index = function(_, k) return methods[k] or function() end end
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
C_Timer = { After = function(_, fn) TIMERS[#TIMERS + 1] = fn end }
date = os.date
NOW = 0
GetServerTime = function() return NOW end
debugprofilestop = function() return 0 end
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
C_QuestLog = { IsQuestFlaggedCompleted = function() return false end, GetTitleForQuestID = function() return nil end }
C_TooltipInfo = { GetHyperlink = function() return nil end }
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
	end,
	GetMapArtLayers = function(map) if map == MAP or map == CHILD or map == PARENT then return LAYER end end,
	GetMapArtLayerTextures = function() return {} end,
	GetPlayerMapPosition = function(map) if map == MAP then return { x = 0.4, y = 0.6 } end end,
	GetBestMapForUnit = function() return MAP end,
	GetMapInfoAtPosition = function(map) if map == PARENT then return C_Map.GetMapInfo(MAP) end end,
	GetMapHighlightInfoAtPosition = function() return nil end,
	GetMapChildrenInfo = function(map) if map == MAP then return { C_Map.GetMapInfo(CHILD) } end return {} end,
	GetMapRectOnMap = function() return 0.2, 0.4, 0.2, 0.4 end,
	GetWorldPosFromMapPos = function() return 0, { x = 0, y = 0 } end,
}
MOUSE = false
WC = {
	Mouse = function() return MOUSE end,
	Has = function() return false end, Use = function() return {} end,
	HasAtlas = function() return { width = 32, height = 32 } end, Module = function() return { On = function() end } end,
	MarkFocusable = function() end, MarkIgnored = function() end, RereadCursor = function() end,
	AimCursor = function(_, b) SELECT(b) end, IsFocused = function() return true end,
	Perf = { Wrap = function(_, fn) return fn end },
	Window = { Menu = function() end },
	Companion = { LOG_KEEP = 300, window = function() return WINDOW end,
		AddTab = function(name, build) TAB = { name = name, build = build } end },
}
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
-- Blizzard's cursor's jump overrides, kept to walk the rows as it would
SMART_NAV_INPUT_DIRECTION = { UP = { dirKey = "up" }, DOWN = { dirKey = "down" }, LEFT = { dirKey = "left" }, RIGHT = { dirKey = "right" } }
OVERRIDES = {}
function SmartNavigation_AddJumpNavigationOverride(b, dir, to)
	OVERRIDES[b] = OVERRIDES[b] or {}
	OVERRIDES[b][dir.dirKey] = to
end
"""

DRAW = r"""
local C = HarvestChecklist
local page = CreateFrame("Frame")
SHOWN[#SHOWN + 1] = TAB.name
TAB.build(page)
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
			if t.open > 0 then problem("%s: things with open questions and no pin", label) break end
		end
		return out
	end
	local view = rawget(layer, "anchor")
	local x0, y0 = -(rawget(layer, "ox") or 0), rawget(layer, "oy") or 0
	local x1, y1 = x0 + view.w, y0 + view.h
	for _, t in ipairs(C.Things(MAP)) do
		if t.open > 0 then
			local u, v
			if t.x then u, v = t.x / m.w, t.y / m.h else
				u, v = (t.cell % m.cols + 0.5) * C.Grid.CELL / m.w, (math.floor(t.cell / m.cols) + 0.5) * C.Grid.CELL / m.h
			end
			spots[#spots + 1] = { u * layer.w, v * layer.h }
		end
	end
	local function near(a, b, d) return (a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 < d * d end
	for i, p in ipairs(out) do
		local on = false
		for _, sp in ipairs(spots) do
			if math.abs(sp[1] - p[1]) < 1e-6 and math.abs(sp[2] - p[2]) < 1e-6 then on = true end
		end
		if not on then problem("%s: a pin at %.2f, %.2f on no thing's spot", label, p[1], p[2]) end
		if p[1] < x0 - 1e-6 or p[1] > x1 + 1e-6 or p[2] < y0 - 1e-6 or p[2] > y1 + 1e-6 then
			problem("%s: a pin at %.1f, %.1f outside the view %.1f..%.1f, %.1f..%.1f", label, p[1], p[2], x0, x1, y0, y1)
		end
		for j = i + 1, #out do
			if near(p, out[j], PIN - 1e-6) then problem("%s: pins at %.1f, %.1f and %.1f, %.1f nearer than a pin", label, p[1], p[2], out[j][1], out[j][2]) end
		end
	end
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
local function rowsShown()
	local out = {}
	for _, f in ipairs(FRAMES) do
		if rawget(f, "entry") and f.shown then out[#out + 1] = f end
	end
	table.sort(out, function(a, b) return a.top < b.top end)
	return out
end
-- the rule, said again: a thing is seen when a question of it is Harvest's own or answered
local function seenThing(q, cell)
	if not (q.npc or q.object) then return true end
	for _, t in ipairs(C.Things(MAP)) do
		if t.cell == cell and t.npc == q.npc and t.object == q.object then
			for _, x in ipairs(t.questions) do
				if x.source == "harvest" or not x.open then return true end
			end
		end
	end
	return false
end
NEWS = 0
function style(f, q, cell)
	local greyed = (q.open and not seenThing(q, cell)) and true or false
	if (rawget(f, "expected") or false) ~= greyed or (rawget(f.icon, "desat") or false) ~= greyed then
		problem("cell %d: %s greyed %s, its row says %s", cell, q.key, tostring(greyed), tostring(rawget(f, "expected")))
	end
	local isNew = q.source == "harvest" and C.Sources.State() == "ready"
		and (q.npc and not C.Sources.Npc(q.npc) or (not q.npc and q.object and not C.Sources.Object(q.object))) or false
	if (f.text.text:find("new|r", 1, true) ~= nil) ~= isNew then problem("cell %d: %s new %s, its row: %s", cell, q.key, tostring(isNew), f.text.text) end
	if isNew then NEWS = NEWS + 1 end
end
-- the open rows: what Harvest saw before what only the database expects
function order(cell)
	local greyed = false
	for _, f in ipairs(rowsShown()) do
		local q = rawget(f, "question")
		if not (q and q.open) then break end
		if rawget(f, "expected") then greyed = true elseif greyed then problem("cell %d: %s listed after what is only expected", cell, q.key) end
	end
end
-- the controller's walk down the rows, as Blizzard's cursor takes the rows' overrides
local function says(key, words)
	for _, p in ipairs(page.pad.prompts()) do
		if p[1] == key and p[2] == words then return true end
	end
end
function walk(cell, map, visit)
	local shown = rowsShown()
	if #shown == 0 then return end
	if CURSOR ~= shown[1] then return problem("cell %d: cross on the map left the cursor off the first row", cell) end
	local seen, f, opened = {}, CURSOR, false
	for _ = 1, 200 do
		SELECT(f)
		seen[f] = true
		visit(f)
		if page.pad.move then problem("cell %d: the d-pad moves the map's cursor while Blizzard's is on a row", cell) end
		if page.pad.circle ~= nil and not says("PAD2", "Map") then problem("cell %d: circle goes to the map unsaid", cell) end
		local o = OVERRIDES[f] or {}
		if o.left ~= true or o.right ~= true then problem("cell %d: left or right leaves a row", cell) end
		if f == shown[1] and (type(o.up) ~= "function" or o.up() ~= map) then problem("cell %d: up from the first row is not the map", cell) end
		if rawget(f, "toggle") and not opened then
			opened = true
			local before = #rowsShown()
			f.scripts.OnClick(f)
			if #rowsShown() <= before then problem("cell %d: cross on the answered row opened nothing", cell) end
		elseif rawget(f, "question") then
			f.scripts.OnClick(f)
		end
		local down = type(o.down) == "function" and o.down()
		if down == nil or down == false then return problem("cell %d: no way down from a row", cell) end
		if down == true then break end
		if not (rawget(down, "entry") and down.shown) then return problem("cell %d: down leads off the rows", cell) end
		if down.top <= f.top then return problem("cell %d: down goes up", cell) end
		f = down
	end
	for _, r in ipairs(rowsShown()) do
		if not seen[r] then problem("cell %d: a row the cursor never reaches", cell) end
	end
	-- the answered closed again with the cursor on the last row: the cursor comes onto a row shown
	local last = CURSOR
	if opened then
		for _, r in ipairs(rowsShown()) do
			if rawget(r, "toggle") then r.scripts.OnClick(r) end
		end
		if not last.shown and not (CURSOR and CURSOR.shown) then
			problem("cell %d: the cursor's row hidden and the cursor left on it", cell)
		end
	end
	-- circle from the list: the cursor on the map, the d-pad its cursor's again, cross choosing
	if not page.pad.circle then return problem("cell %d: no circle back to the map from the list", cell) end
	page.pad.circle()
	if CURSOR ~= map or not page.pad.move or page.pad.circle or not says("PAD1", "Choose") then
		problem("cell %d: circle from the list did not put the cursor on the map with its keys", cell)
	end
end
TABLIKE = CreateFrame("Button")
local function every()
	page.scripts.OnShow(page)
	frames(3)
	local m = C.Map(MAP)
	for cell = 0, m.cols * m.rows - 1 do
		local col, row = cell % m.cols, math.floor(cell / m.cols)
		local map = page.pad.first()
		-- Blizzard's cursor elsewhere (a tab): the d-pad is not the map's, cross not the map's
		SELECT(TABLIKE)
		if page.pad.move or says("PAD1", "Choose") then problem("cell %d: the map's keys answer with the cursor off the map", cell) end
		SELECT(map)
		-- the cursor walked onto the cell from the map's corner, then chosen (cross)
		for _ = 1, 3 do page.pad.move(-m.cols, -m.rows) end
		for _ = 1, col do page.pad.move(1, 0) end
		for _ = 1, row do page.pad.move(0, 1) end
		C.CellQuestions(MAP, cell)
		map.scripts.OnClick(map, "LeftButton")
		local function visit(f)
			local q = rawget(f, "question")
			if not q then return end
			kinds[q.kind] = true
			subs[#subs + 1] = f.sub.text
			style(f, q, cell)
		end
		if MOUSE then
			-- the answered row opened, then every row hovered (its short line and tooltip) and clicked
			for _, f in ipairs(FRAMES) do
				if rawget(f, "toggle") and f.shown then f.scripts.OnClick(f) end
			end
			for _, f in ipairs(FRAMES) do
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
		order(cell)
		frames(1)
		for _, item in ipairs(page.pad.menu()) do SHOWN[#SHOWN + 1] = item[1] end
		local label = page.pad.squareLabel()
		if label then SHOWN[#SHOWN + 1] = label end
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
MOUSE = true
every()
HarvestDB.on = false
frames(2)
return kinds, subs, prompts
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
                    nameplateMaxDistance="45", nameplateShowFriendlyNpcs="1", nameplateShowEnemies="1")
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
    has no role ("drops"); creature 50 was seen and is in no database (new)."""
    head = {"kind": "session", "time": 1000, "schema": 7, "character": "c1", "class": 1, "race": 2, "faction": "Horde",
            "level": 10, "nameplateMaxDistance": "45", "nameplateShowFriendlyNpcs": "1", "nameplateShowEnemies": "1"}
    recs = [
        {"kind": "offer", "src": "npc", "id": 1, "window": "gossip", "rows": []},
        {"kind": "done", "base": True, "add": "1"},
        {"kind": "log", "rows": [{"quest": 3, "state": "ready"}]},
        {"kind": "offer", "src": "npc", "id": 2, "window": "gossip", "rows": [{"quest": 5, "state": "offer"}]},
        {"kind": "unit", "via": "plate", "npc": 50, "level": 5, "class": "normal", "reaction": 5, "map": MAP, "x": 500, "y": 500},
        {"kind": "at", "map": MAP, "x": 500, "y": 500},
    ]
    lines = [M.Line(tc.to_lua(lua, head), 0)] + [M.Line(tc.to_lua(lua, r), 1 + i) for i, r in enumerate(recs)]
    quests = {1: {"title": "Q1", "start": {"npc": [1]}, "end": {"npc": [1]}},
              2: {"title": "Q2", "all": [1], "start": {"npc": [1]}, "end": {"npc": [1]}},
              3: {"title": "Q3", "start": {"npc": [5]}, "end": {"npc": [3]}}}
    roles = {n: [] for n in range(1, 9)}
    roles[4] = ["vendor"]
    return ["\n".join(lines)], 1000 + len(recs) + 10, quests, roles


def world(seed, plant=False):
    rnd = random.Random(seed)
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    g = lua.globals()
    g.MAP, g.CHILD, g.PARENT, g.MW, g.MH = MAP, 9, 1, W, H
    lua.execute(GAME)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    child = re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine)
    lua.execute(child.group(0))
    lua.execute(open(os.path.join(CORE, "Style.lua"), encoding="utf-8").read())
    M = lua.execute(open(os.path.join(ROOT, "addon", "Harvest", "Model.lua"), encoding="utf-8").read())
    if plant:
        chunks, now, quests, roles = planted(lua, M)
    else:
        chunks, now = journal(lua, M, rnd)
        quests, roles = None, None
        if rnd.random() < 0.7:
            quests = {q: tc.random_quest(rnd, q, list(range(1, 10))) for q in range(1, 10) if rnd.random() < 0.85}
            for q in quests:
                for key in ("start", "end"):
                    quests[q].setdefault(key, {"npc": rnd.sample(range(1, 9), rnd.choice([0, 1, 2]))})
    g.NOW = now
    g.HarvestDB = lua.table_from({"on": True, "seq": len(chunks), "chunks": lua.table_from({i + 1: c for i, c in enumerate(chunks)})})
    g.HarvestCharacterDB = lua.table_from({"id": "c1"})
    if quests is not None:
        def to_codex(q):
            c = quests[q]
            return tc.to_lua(lua, {"title": c.get("title"), "level": c.get("level"), "minLevel": c.get("min"), "faction": c.get("side"),
                                   "pre": c.get("all"), "preAny": c.get("any"), "closedBy": c.get("closedBy"), "parent": c.get("parent"),
                                   "skill": c.get("skill"), "skillRank": c.get("rank"), "repeatable": c.get("repeatable"),
                                   "start": c["start"], "end": c["end"]})

        def npc(n):
            return tc.to_lua(lua, {"roles": roles[n] if roles else rnd.choice([[], ["vendor"], ["trainer:164"]]),
                                   "spawns": [{"map": MAP, "x": rnd.uniform(1, 99), "y": rnd.uniform(1, 99)}]})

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
    kinds, subs, prompts = lua.execute(DRAW)
    return (list(g.SHOWN.values()), {k for k in kinds.keys()}, list(subs.values()), set(prompts.keys()),
            int(g.PINS), list(g.PINPROBLEMS.values()), bool(g.PANNED), int(g.NEWS))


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
    drawn, panned, news = 0, 0, 0
    for i in range(worlds):
        # the first world is planted with every required kind; the rest are random
        shown, k, subs, prompts, pins, pin_problems, moved, n = world(rnd.randrange(1 << 30), plant=i == 0)
        news += n
        kinds |= k
        texts += len(shown)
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
    for want in ("offers", "now", "handin", "quest", "ground", "sells", "drops"):
        if want not in kinds:
            problems.append("no %s question was drawn in %d worlds" % (want, worlds))
    for p in problems[:15]:
        print("FAIL", p)
    print("%d worlds, seed %d: %d texts and %d pins drawn, %d views panned, %s" % (worlds, seed, texts, drawn, panned, "ok" if not problems else "%d problems" % len(problems)))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
