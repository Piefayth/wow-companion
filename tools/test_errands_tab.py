"""The Errands tab draws a plan as its route (python -I tools/test_errands_tab.py; needs lupa).

Loads the real Style.lua, ScrollBar.lua and ErrandsTab.lua (and WC.ChildFrame cut from Engine.lua)
on a stand-in of the game's frames that records each region's points, size, texture, text and
shown state, with a stand-in of WC.Errands holding one plan of six steps at five stops (two done,
one of them on another map). It shows the tab, then goes into the plan, and holds the window
design's route (section 4.3): a plan's row says its stops done of all at its right; inside the plan
the steps stand right of the vine (indented), a joint on the vine at each stop (its number in the
minimap ring, ticked when done), the stop headed to larger; over the details the route's map holds
the stops on the chosen stop's map as numbered pins with a leg between each two, done ones ticked;
and no frame is made with a parent while drawing (the window's rule, tools/test_window_frames.py).
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")

GAME = r"""
DRAWING, MADE = false, 0
REGIONS = {}
local Region = {}
local function region(parent, kind)
	local r = setmetatable({ parent = parent, kind = kind, w = 400, h = 300, text = "", shown = true, scripts = {}, hooks = {}, points = {} }, Region)
	REGIONS[#REGIONS + 1] = r
	return r
end
local methods = {
	GetWidth = function(s) return s.w end, GetHeight = function(s) return s.h end,
	SetWidth = function(s, w) s.w = w end, SetHeight = function(s, h) s.h = h end,
	SetSize = function(s, w, h) s.w, s.h = w, h end,
	GetFrameLevel = function() return 1 end, GetEffectiveScale = function() return 1 end,
	GetVerticalScroll = function() return 0 end, GetVerticalScrollRange = function() return 0 end,
	GetStringHeight = function() return 12 end, GetStringWidth = function(s) return #(s.text or "") * 6 end,
	GetUnboundedStringWidthForText = function(_, t) return #t * 6 end,
	GetText = function(s) return s.text end, SetText = function(s, t) s.text = t end,
	GetTextColor = function() return 1, 1, 1 end,
	GetTop = function() return 100 end, GetBottom = function() return 0 end,
	SetPoint = function(s, ...) s.points = s.points or {} s.points[#s.points + 1] = { ... } end,
	ClearAllPoints = function(s) s.points = {} end,
	Show = function(s) s.shown = true end, Hide = function(s) s.shown = false end,
	SetShown = function(s, on) s.shown = on and true or false end,
	IsShown = function(s) return s.shown end,
	IsVisible = function(s) local f = s while f do if not f.shown then return false end f = f.parent end return true end,
	GetParent = function(s) return s.parent end, SetParent = function(s, p) s.parent = p end,
	SetTexture = function(s, t) s.texture = t end, SetAtlas = function(s, a) s.atlas = a end,
	CreateTexture = function(s) return region(s, "Texture") end, CreateFontString = function(s) return region(s, "FontString") end,
	CreateLine = function(s) return region(s, "Line") end,
	GetNormalTexture = function(s) return region(s) end, GetPushedTexture = function(s) return region(s) end,
	GetHighlightTexture = function(s) return region(s) end, GetDisabledTexture = function(s) return region(s) end,
	IsEnabled = function() return true end,
	SetScript = function(s, k, f) s.scripts[k] = f end, GetScript = function(s, k) return s.scripts[k] end,
	HookScript = function(s, k, f) s.hooks[k] = s.hooks[k] or {} table.insert(s.hooks[k], f) end,
}
-- a method of the game's (luagame.strict) this does not keep is a no-op, a name no frame has
-- reads nil, so calling a misspelt one fails as in the game; a field never set reads nil
Region.__index = function(_, k)
	if methods[k] then return methods[k] end
	if type(k) == "string" and Known(k) then return function() end end
end
function CreateFrame(kind, name, parent, template)
	if parent ~= nil and DRAWING then
		error("a " .. kind .. " made with a parent while drawing:\n" .. debug.traceback(), 2)
	end
	if DRAWING then MADE = MADE + 1 end
	local f = region(parent, kind)
	if name then _G[name] = f end
	return f
end
function CreateFont(name) local f = region() _G[name] = f return f end
for _, font in ipairs({ "GameFontHighlight", "GameFontHighlightSmall", "GameFontNormal", "GameFontNormalSmall",
	"GameFontNormalLarge", "ChatFontNormal", "GameFontDisableSmall", "GameFontHighlightMed2" }) do
	_G[font] = region()
end
GameTooltip = region()
UIParent = region()
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
C_Item = { GetItemNameByID = function() return "an item" end, GetItemCount = function() return 0 end }
C_QuestLog = { GetTitleForQuestID = function(id) return id == 96913 and "Field of Honor: Week 2" or nil end,
	RequestLoadQuestByID = function() end }
C_Map = { GetMapInfo = function(m) return { name = "Map " .. m } end, GetBestMapForUnit = function() return 1454 end,
	GetPlayerMapPosition = function() return { x = 0.5, y = 0.6 } end }
GetPlayerFacing = function() return 1 end
C_Timer = { After = function() end }
date, time = os.date, os.time
GetPhysicalScreenSize = function() return 3840, 2160 end
CreateColor = function() return {} end
hooksecurefunc = function() end
GetMoneyString = function(c) return tostring(c) end
WC = {
	Module = function() return { On = function() end } end,
	HasAtlas = function() return true end, Mouse = function() return false end,
	MarkFocusable = function() end, MarkIgnored = function() end, RereadCursor = function() end,
	AfterCombat = function(f) f() end, Use = function() end, Has = function() end,
	Companion = { LOG_KEEP = 300, AddTab = function(name, fill) TAB = fill end },
}
-- the Compendium's map art, standing in: a map 1002 by 668
HarvestChecklist = { MapArt = { New = function() return {
	Draw = function() return { layerWidth = 1002, layerHeight = 668 } end, Layout = function() end, Shade = function() end } end } }

-- one plan, six steps at five stops: Smith (done), Innkeeper (done), Mailbox (two steps), Auction
-- house, and Trak'gen on another map
local function place(name, map, x, y) return { name = name, map = map, x = x, y = y } end
local A, B, C, D, F = place("Smith", 1454, 40, 50), place("Innkeeper", 1454, 45, 55), place("Mailbox", 1454, 52, 60),
	place("Auction house", 1454, 60, 48), place("Trak'gen", 1411, 30, 30)
local steps = {}
for i, s in ipairs({ { A, true }, { B, true }, { C }, { C }, { D }, { F } }) do
	steps[i] = { id = i, step = i, plan = "Town run", text = "Step " .. i, place = s[1], at = s[1], done = {},
		doneAt = s[2] and 1 or nil, added = 0 }
end
-- the step the page opens on asks a quest taken: said by its title, never its ID
steps[3].done = { quest = { id = 96913, state = "accepted" } }
WC.Errands = {
	Views = {}, C_PLACE = "", Plan = function(name) return name == "Town run" and steps or {} end,
	List = function() return steps end, Where = function(e) return e.at end, Measured = function() return nil end,
	Store = function() return { following = "Town run" } end,
	MinutesText = function(s) return s .. " s" end, HaveOf = function() return 0 end, ZoneName = function() return "" end,
}
"""

DRAW = r"""
TAB(PAGE)
DRAWING = true
local function fire(f, k) for _, h in ipairs(f.hooks[k] or {}) do h(f) end end
fire(PAGE, "OnShow")
local front = {}
for _, r in ipairs(REGIONS) do
	if r.kind == "FontString" and r.shown and r.text == "2/5" then front.right = true end
end
-- into the plan: the plan row's click
local planRow
for _, r in ipairs(REGIONS) do
	if r.kind == "Button" and r.entry and r.entry.planRow then planRow = r end
end
assert(planRow, "no plan row on the front")
-- the head's count is the plans and errands listed; the row's words stop short of its value
local listed = 0
for _, r in ipairs(REGIONS) do
	if r.kind == "Button" and r.entry and r.shown and (r.entry.planRow or not r.entry.plan) then listed = listed + 1 end
end
for _, r in ipairs(REGIONS) do
	if r.kind == "FontString" and r.shown and type(r.text) == "string" and r.text:match("^Plans  ") then
		front.count = tonumber(r.text:match("(%d+)|r$")) front.listed = listed
	end
end
local right = planRow.right
front.overlap = not (right and right.shown and planRow.detail.w == planRow.text.w
	and planRow.text.w + right:GetStringWidth() + 10 <= 400)
planRow.scripts.OnClick(planRow, "LeftButton")
return front, MADE
"""


def shown_up(lua_r):
    f = lua_r
    while f is not None:
        if not f["shown"]:
            return False
        f = f["parent"]
    return True


def main():
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(GAME)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    child = re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine)
    if not child:
        sys.exit("WC.ChildFrame not found in Engine.lua")
    lua.execute(child.group(0))
    for path in (os.path.join(CORE, "Style.lua"), os.path.join(CORE, "ScrollBar.lua"),
                 os.path.join(ROOT, "addon", "WowCompanion_Errands", "ErrandsTab.lua")):
        lua.execute(open(path, encoding="utf-8").read())
    lua.execute("PAGE = CreateFrame('Frame')")
    front, made = lua.execute(DRAW)
    problems = []
    if not front["right"]:
        problems.append("the plan's row does not say 2/5 stops done at its right")
    if front["count"] != front["listed"]:
        problems.append("the head counts %s but the front lists %s" % (front["count"], front["listed"]))
    if front["overlap"]:
        problems.append("the plan row's words do not stop short of its value at the right")
    regions = list(lua.eval("REGIONS").values())
    texts = [str(r["text"]) for r in regions if r["kind"] == "FontString" and shown_up(r) and r["text"]]
    raw = [t for t in texts if re.search(r"\b(quest|item|NPC) \d+", t)]
    if raw:
        problems.append("a raw ID shown: %s" % raw[:3])
    if not any("Field of Honor: Week 2 taken" in t for t in texts):
        problems.append("the quest step does not name its quest: %s" % [t for t in texts if "quest" in t.lower()][:3])

    def visible(r):
        return shown_up(r)

    ring = r"Interface\Minimap\MiniMap-TrackingBorder"
    tick = r"Interface\RaidFrame\ReadyCheck-Ready"
    rings = [r for r in regions if r["kind"] == "Texture" and r["texture"] == ring and visible(r)]
    sizes = sorted(int(r["w"]) for r in rings)
    # joints: 5 stops, the one headed to 52; pins on the map: the 4 stops on its map, the chosen 40
    if sizes.count(52) != 1:
        problems.append("not exactly one joint for the stop headed to (52): sizes %s" % sizes)
    if sizes.count(30) + sizes.count(40) + sizes.count(52) != 5 + 4:
        problems.append("joints and pins: %s, wanted 5 joints and 4 pins" % sizes)
    ticks = [r for r in regions if r["kind"] == "Texture" and r["texture"] == tick and visible(r)]
    if len(ticks) != 4:
        problems.append("%d ticks shown, wanted 4 (two done stops, as joints and as pins)" % len(ticks))
    numbers = sorted(str(r["text"]) for r in regions if r["kind"] == "FontString" and visible(r) and str(r["text"]) in ("1", "2", "3", "4", "5"))
    if numbers != ["3", "3", "4", "4", "5"]:
        problems.append("numbers shown %s, wanted 3, 4 (joints and pins) and 5 (a joint only: on another map)" % numbers)
    legs = [r for r in regions if r["kind"] == "Line" and visible(r)]
    if len(legs) != 3:
        problems.append("%d legs drawn, wanted 3 between the 4 stops on the map" % len(legs))
    # the steps indented right of the vine
    rows = [r for r in regions if r["kind"] == "Button" and r["entry"] is not None and visible(r)]
    xs = {p[3] for r in rows for p in [list(pt.values()) for pt in r["points"].values()] if p[0] == "TOPLEFT"} if rows else set()
    if not rows or xs != {30}:
        problems.append("the plan's steps are not indented right of the vine: TOPLEFT x %s" % xs)
    for p in problems:
        print("FAIL", p)
    if problems:
        return 1
    print("errands route: %d joints, %d pins, %d legs, %d ticks; %d frames made while drawing, none with a parent"
          % (5, 4, len(legs), len(ticks), made))
    return 0


if __name__ == "__main__":
    sys.exit(main())
