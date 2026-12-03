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
worlds. The map's pins are drawn: with the whole zone in view, a pin for things with open
questions whenever there are any, and no two pins nearer than a bucket (Window.lua's BUCKET:
pins never carpet the map). No frame is made with a parent once the tab is built (WC.ChildFrame).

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
BUCKET = 32  # Window.lua's: a pin's side, twice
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
	SetAtlas = function(s, name) s.atlas = name end,
	SetColorTexture = function(s) s.atlas = nil end,
	SetPoint = function(s, point, rel, _, x, y)
		if type(rel) == "table" then s.anchor = rel end
		if point == "CENTER" and type(x) == "number" then s.cx, s.cy = x, y end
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
C_GamePad = { GetActiveDeviceID = function() return 0 end, GetDeviceMappedState = function() return nil end,
	StickIndexToConfigName = function() return nil end }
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
	AimCursor = function() end, IsFocused = function() return true end,
	Perf = { Wrap = function(_, fn) return fn end },
	Window = { Menu = function() end },
	Companion = { LOG_KEEP = 300, window = function() return nil end,
		AddTab = function(name, build) TAB = { name = name, build = build } end },
}
Harvest = { On = function(fn) HARVEST_ON = fn end }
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
-- the pins on the map: shown textures with an atlas, placed by their middle on their own parent
local function pins()
	local out = {}
	for _, f in ipairs(FRAMES) do
		local cx = rawget(f, "cx")
		if f.shown and rawget(f, "atlas") and rawget(f, "anchor") == f.parent and cx then out[#out + 1] = { cx, f.cy } end
	end
	return out
end
local open = 0
for _, t in ipairs(C.Things(MAP)) do
	if t.open > 0 then open = open + 1 end
end
PINS = pins()
OPEN = open
local function every()
	page.scripts.OnShow(page)
	frames(3)
	local m = C.Map(MAP)
	for cell = 0, m.cols * m.rows - 1 do
		local col, row = cell % m.cols, math.floor(cell / m.cols)
		local map = page.pad.first()
		map.scripts.OnEnter(map)
		-- the cursor walked onto the cell from the map's corner, then chosen (cross)
		for _ = 1, 3 do page.pad.move(-m.cols, -m.rows) end
		for _ = 1, col do page.pad.move(1, 0) end
		for _ = 1, row do page.pad.move(0, 1) end
		C.CellQuestions(MAP, cell)
		map.scripts.OnClick(map, "LeftButton")
		-- the answered row opened, then every row hovered (its short line and tooltip) and clicked
		for _, f in ipairs(FRAMES) do
			if rawget(f, "toggle") and f.shown then f.scripts.OnClick(f) end
		end
		for _, f in ipairs(FRAMES) do
			local q = rawget(f, "question")
			if q and f.shown and f.scripts.OnEnter then
				kinds[q.kind] = true
				f.scripts.OnEnter(f)
				subs[#subs + 1] = f.sub.text
				f.scripts.OnClick(f)
				f.scripts.OnLeave(f)
			end
		end
		frames(1)
		for _, item in ipairs(page.pad.menu()) do SHOWN[#SHOWN + 1] = item[1] end
		local label = page.pad.squareLabel()
		if label then SHOWN[#SHOWN + 1] = label end
	end
	-- the foot's prompts out of the zoom mode and in it (a frame then ends it: the stand-in's
	-- window never has the controller's focus)
	for _ = 1, 2 do
		for _, p in ipairs(page.pad.stickPrompts()) do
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
    quests, npcs = list(range(1, 10)), list(range(1, 9))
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


def world(seed):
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
    chunks, now = journal(lua, M, rnd)
    g.NOW = now
    g.HarvestDB = lua.table_from({"on": True, "seq": len(chunks), "chunks": lua.table_from({i + 1: c for i, c in enumerate(chunks)})})
    g.HarvestCharacterDB = lua.table_from({"id": "c1"})
    db = rnd.random() < 0.7
    if db:
        quests = {q: tc.random_quest(rnd, q, list(range(1, 10))) for q in range(1, 10) if rnd.random() < 0.85}
        for q in quests:
            for key in ("start", "end"):
                quests[q].setdefault(key, {"npc": rnd.sample(range(1, 9), rnd.choice([0, 1, 2]))})

        def to_codex(q):
            c = quests[q]
            return tc.to_lua(lua, {"title": c.get("title"), "level": c.get("level"), "minLevel": c.get("min"), "faction": c.get("side"),
                                   "pre": c.get("all"), "preAny": c.get("any"), "closedBy": c.get("closedBy"), "parent": c.get("parent"),
                                   "skill": c.get("skill"), "skillRank": c.get("rank"), "repeatable": c.get("repeatable"),
                                   "start": c["start"], "end": c["end"]})

        def npc(n):
            return tc.to_lua(lua, {"roles": rnd.choice([[], ["vendor"], ["trainer:164"]]),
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
    pins = [(p[1], p[2]) for p in g.PINS.values()]
    return (list(g.SHOWN.values()), {k for k in kinds.keys()}, list(subs.values()), set(prompts.keys()),
            pins, int(g.OPEN))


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
    drawn = 0
    for i in range(worlds):
        shown, k, subs, prompts, pins, open_things = world(rnd.randrange(1 << 30))
        kinds |= k
        texts += len(shown)
        drawn += len(pins)
        for text in shown:
            m = BANNED.search(text) or WORDY.search(text)
            if m:
                problems.append("world %d shows %r: %s" % (i, m.group(0), text))
        for sub in subs:
            if len(sub) > SHORT:
                problems.append("world %d: a row's short line of %d characters: %s" % (i, len(sub), sub))
        if "PADLSTICKAXIS" not in prompts or "PADRSTICK" not in prompts:
            problems.append("world %d: the zoom's keys not in the window's foot: %s" % (i, sorted(prompts)))
        if open_things and not pins:
            problems.append("world %d: %d things with open questions and no pin" % (i, open_things))
        for a in range(len(pins)):
            for b in range(a + 1, len(pins)):
                if max(abs(pins[a][0] - pins[b][0]), abs(pins[a][1] - pins[b][1])) < BUCKET - 1e-6:
                    problems.append("world %d: pins at %s and %s overlap a bucket" % (i, pins[a], pins[b]))
    if not drawn:
        problems.append("no pin was drawn in %d worlds" % worlds)
    for want in ("offers", "now", "handin", "quest", "ground", "sells", "drops"):
        if want not in kinds:
            problems.append("no %s question was drawn in %d worlds" % (want, worlds))
    for p in problems[:15]:
        print("FAIL", p)
    print("%d worlds, seed %d: %d texts and %d pins drawn, %s" % (worlds, seed, texts, drawn, "ok" if not problems else "%d problems" % len(problems)))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
