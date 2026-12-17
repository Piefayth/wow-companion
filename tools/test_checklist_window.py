"""Every word the Compendium tab shows, drawn and read back (python -I tools/guard.py
tools/test_checklist_window.py [worlds] [seed]; needs `pip install lupa`).

Nothing is ever called complete, done or finished (the player, 2026-12-02), and the tab is spare
with words (the player, 2026-12-02: "too many words everywhere"): no "not on this map", no "again",
no cut-off text (a trailing ellipsis), no count of a zone's questions. The rules are about what the player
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
import random
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from wowsim.compendium import ADDON, MAP, ROOT, SAMPLE, W, WEST, setup

BANNED = re.compile(r"\b(complete|completed|done|finished)\b", re.I)
DESIGN_WORDS = re.compile(r"^(Heat: )?…$|^Checking what is known…$|^[^,]+(, [^,]+)+…$|Players have finished it;|Nobody has been seen finishing it\.|^quest reward, quest not seen done$")
WORDY = re.compile(r"not on this map|\bagain\b|\.\.\.|\u2026|questions in this zone|\d+ open, \d+ answered", re.I)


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
AIM_PROVIDER = r"""
local use,has=WC.Use,WC.Has
WC.Use=function(k) if k=="nav" then return {aim=function() return "accepted" end} end return use(k) end
WC.Has=function(k,m) return k=="nav" and m=="aim" or has(k,m) end
"""

BOOK = AIM_PROVIDER + r"""
local C = HarvestChecklist
local page = BOOKPAGE
local UI, nav, B = WowCompanionCompendium.BookUI, WowCompanionCompendium.BookNav, C.Book
local function frames(n, dt)
	for _ = 1, n do TICK(dt or 0.6) end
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
	for i = 1, #WowCompanionCompendium.BookList.stops() do
		local s = WowCompanionCompendium.BookList.slotOf()[i]
		out[i] = WowCompanionCompendium.BookList.painted()[i] or { stop = i, entry = WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[i]], line = s.line, col = s.col, lit = { shown = false }, unpainted = true }
	end
	return out
end
-- the painted rows held to the layout: every stop in view painted where its slot says, no frame
-- for a stop out of the view's reach, and never more row frames than the view's height holds
-- three times over (the view and a view either side; tiles a line of them a row's height)
local function painted(where)
	local h = WowCompanionCompendium.BookList.viewH()
	for i = 1, #WowCompanionCompendium.BookList.stops() do
		local s, b = WowCompanionCompendium.BookList.slotOf()[i], WowCompanionCompendium.BookList.painted()[i]
		local inView = s.top + s.h > WowCompanionCompendium.BookList.scroll() and s.top < WowCompanionCompendium.BookList.scroll() + h
		if inView and not b then problem("%s: stop %d in view and not painted", where, i) end
		if b then
			if not b.shown then problem("%s: stop %d painted hidden", where, i) end
			local y = rawget(b, "oy")
			if y and math.abs(y + (s.top - WowCompanionCompendium.BookList.scroll())) > 0.01 then problem("%s: stop %d painted at %s, its slot at %s", where, i, tostring(y), tostring(-(s.top - WowCompanionCompendium.BookList.scroll()))) end
		end
		if s.top > WowCompanionCompendium.BookList.scroll() + 2 * h + 1 and b then problem("%s: stop %d painted beyond the view's reach", where, i) end
	end
	local frames, perLine = 0, math.max(1, math.floor((WowCompanionCompendium.BookList.contentFrame():GetWidth() - 8) / 76))
	for _, b in ipairs(WowCompanionCompendium.BookList.pool()) do if b.shown then frames = frames + 1 end end
	if frames > math.ceil(3 * h / 20 + 2) * perLine then problem("%s: %d row frames shown for a view %d high", where, frames, h) end
end
local function keys()
	local t = {}
	for _, b in ipairs(shown()) do t[#t + 1] = b.entry.key end
	return table.concat(t, ",")
end
-- which rows a list holds (the rule: a press never changes which rows; popping back to a list that
-- depends on where the player stands sorts it again, the design's section 5)
local function held()
	WowCompanionCompendium.BookList.layAll()
	local t = {}
	for _, b in ipairs(shown()) do t[#t + 1] = b.entry.key end
	table.sort(t)
	return table.concat(t, ",")
end
local function under() return WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[WowCompanionCompendium.BookList.selected()] or 0] end
-- frames until what the page shows has arrived (bounded: a stalled queue fails)
local function settle(where)
	for _ = 1, 400 do
		if not C.BookStore.finding() then frames(1) return end
		frames(1)
	end
	problem("%s: still finding after 400 frames", where)
end
-- the preview's lit pins (the chosen thing's, larger, never a shadow or the arrow) and ring
-- the preview's camera brought to rest (pins are placed where the view shows them)
local function rest()
	local E = WowCompanionCompendium.BookMap.E
	for _ = 1, 600 do
		if not E.easing then return end
		WC.Motion.Step(1 / 60)
	end
	problem("map camera never settled")
end
local function lit()
	rest()
	local n = 0
	-- Row icons share the pins' centre anchor. The pool's array holds every allocated row.
	local rows = {}
	for _, b in ipairs(WowCompanionCompendium.BookList.pool()) do rows[b.icon] = true end
	for _, f in ipairs(FRAMES) do
		if f.shown and rawget(f, "atlas") and rawget(f, "cx") and not rows[f] and f ~= WowCompanionCompendium.BookMap.arrow and inBook(f) and not (f.colour and f.colour[1] == 0) and (f.w or 0) > 18 then n = n + 1 end
	end
	return n
end
local function want(it)
	if not (it and it.e and it.map == MAP and it.placed and WowCompanionCompendium.BookMap.frame().w > 10) then return nil end
	-- a thing that moves is drawn as its ground and heat, no pin in any look (Book's B.Pins); an area alone
	-- as the area, no pin at its middle
	if it.placed.moved then return 0 end
	return #it.placed.spots
end
-- the trail says the stack's run (Nav.Crumbs: going across starts a new trail at the place's own
-- path): each place's name, the last in the title face (the tool pages' header), folded only into "n more"
local function trail(where)
	local got = {}
	for _, b in ipairs(UI.header.trail.buttons) do if b.shown then got[#got + 1] = b.text.text end end
	local names = {}
	for i, c in ipairs(WC.Nav.Crumbs(nav, C.BookPlaces.name)) do names[i] = c.text end
	if nav:Depth() == 1 then
		-- Home's header is its name alone, no way back
		if #got ~= 1 or got[1] ~= names[1] then problem("%s: Home's header says %s", where, table.concat(got, " > ")) end
		if UI.header.back.shown then problem("%s: Home shows a back arrow", where) end
	else
		if got[1] ~= names[1] or got[#got] ~= names[#names] then
			problem("%s: the trail says %s for %s", where, table.concat(got, " > "), table.concat(names, " > "))
		end
		-- the tab's own name is never a crumb of its own places (the player, 2026-12-04: a tab saying
		-- its name again under itself); a tool's crumbs (another tab's) may name that tab
		local tool = nav.from ~= nil
		for _, t in ipairs(got) do
			if not tool and (t == "Compendium" or t == "COMPENDIUM") then problem("%s: the trail names the tab: %s", where, table.concat(got, " > ")) end
		end
		-- a draw that changes nothing leaves the trail's frames alone (the head stuttered)
		local moved = 0
		local saved = {}
		for _, b in ipairs(UI.header.trail.buttons) do
			saved[b] = { b.ClearAllPoints, b.text.SetText }
			b.ClearAllPoints = function(self, ...) moved = moved + 1 return saved[b][1](self, ...) end
			b.text.SetText = function(self, ...) moved = moved + 1 return saved[b][2](self, ...) end
		end
		WowCompanionCompendium.BookRedraw()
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
	local expect = behind and C.BookPlaces.name(behind.place) or "Close"
	if not MOUSE and back ~= expect then problem("%s: circle says %s, the place behind is %s", where, tostring(back), expect) end
	if (page.pad.circle ~= nil) ~= (nav:Depth() > 1) then problem("%s: circle set %s at depth %d", where, tostring(page.pad.circle ~= nil), nav:Depth()) end
end
-- a thing's page: its sections in the design's order, all reference rows inline
local ORDER = { Instance = 0, Creature = 0, Quest = 0, Item = 0, ["Get it"] = 0, ["Learn it"] = 0, ["Make it"] = 1, Makes = 2, ["How we know"] = 9, Records = 0, Credits = 9, ["Made from"] = 0, Rewards = 4, ["Choose one"] = 4, Reputation = 4, Asks = 4, ["For it"] = 5, Where = 7, Yours = 1, Price = 0, ["Units seen gone"] = 1, ["Used in"] = 5, Services = 1, Sells = 2, Teaches = 3, Quests = 4, Drops = 5, Gave = 5, ["Sold by"] = 2, ["Dropped by"] = 5,
	["Comes from"] = 5, ["Taught by"] = 3, ["Given by"] = 2, ["Offered inside"] = 2, ["Turn in to"] = 3, ["Turn in inside"] = 3,
	["Possible recipient"] = 3, ["Possible recipients"] = 3, ["To fill in"] = 6, In = 7, ["Seen in"] = 7,
	["Flies to"] = 2, ["Refused to open"] = 3, Encounter = 3, Made = 5, Crafted = 5, ["Where crafted"] = 5, ["Variants seen"] = 5 }
-- an NPC's or object's page (the design of 2026-12-08 + round 2 command/fact separation): where it is
-- first, its actions, what it is for, what it drops, passive creature facts, gaps, How we know last
local THING_ORDER = { Where = 0, Actions = 1, Sells = 2, Teaches = 3, Services = 4, ["Flies to"] = 5, Quests = 6, Drops = 7, Gives = 7, Creature = 8,
	Encounter = 9, ["To fill in"] = 9, ["How we know"] = 10 }
-- a level's evidence sections name whose ("Drops (EG Link)"); the sections of a thing's How we know
local LEVEL_ORDER = { Records = 0, Credits = 9 }
local longSections = 0
local function thingPage(where)
	local was = 0
	local key = nav:Top().place.key or ""
	local order = (key:find("^npc:") or key:find("^object:")) and THING_ORDER or (key:find("known:") and LEVEL_ORDER) or ORDER
	for i, it in ipairs(WowCompanionCompendium.BookList.items()) do
		if it.heading then
			local r = order[(it.heading:gsub(" %(another character%)$", ""))]
			if order == LEVEL_ORDER and not r then r = 5 end
			if order == THING_ORDER and not r then
				for _, name in pairs(C.Encounters or {}) do if name == it.heading then r = 8 end end
			end
			-- what it gives by each way, and a group's kills (the window design, 2.4)
			for _, give in ipairs({ "^Skinned", "^Herbs gathered", "^Mined", "^Pickpocketed", "^In a group$", "^While a quest", " from$" }) do
				if not r and it.heading:find(give) then r = 5 end
			end
			if not r then problem("%s: a section %q no page names", where, it.heading)
			elseif r < was then problem("%s: %s after a later section", where, it.heading) end
			was = r or was
			local n = 0
			for j = i + 1, #WowCompanionCompendium.BookList.items() do
				if WowCompanionCompendium.BookList.items()[j].heading then break end
				assert(not WowCompanionCompendium.BookList.items()[j].key:match("^all:"), "reference section truncated")
				n = n + 1
			end
			if n > 6 then longSections = longSections + 1 end
		end
	end
	if key:find("^item:") then
		WowCompanionCompendium.BookList.layAll()
		local step = math.max(1, WowCompanionCompendium.BookList.viewH())
		for y = 0, WowCompanionCompendium.BookList.most(), step do WowCompanionCompendium.BookList.setScroll(y) end
		WowCompanionCompendium.BookList.setScroll(0)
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
		if b.entry.heading or b.entry.note then problem("%s: a heading %s is a stop", where, tostring(b.entry.heading or b.entry.note)) end
	end
	-- a list of this map's things holds every thing of its filter seen here
	if p.kind == "list" and p.set == "nearby" then
		local seenHere, listed = 0, 0
		for _, t in ipairs({ C.BookStore.catalogue.npcs, C.BookStore.catalogue.objects }) do
			for _, e in pairs(t) do if e.maps[MAP] and B.Holds(e, nav:Top().filter or "all") then seenHere = seenHere + 1 end end
		end
		local last, group
		local o = nav:Top().order
		for _, it in ipairs(WowCompanionCompendium.BookList.items()) do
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
	elseif p.kind == "list" and p.set == "todo" and #WowCompanionCompendium.BookList.stops() > 0 then
		views.todo = true
	end
	if p.kind == "thing" then thingPage(where) end
	-- the cursor down every stop: one row lit, the preview's map on its thing
	local n = #WowCompanionCompendium.BookList.stops()
	-- (Home's tiles are walked by line and column: its own check below)
	if n > 0 and not MOUSE and p.kind ~= "home" then
		while WowCompanionCompendium.BookList.selected() > 1 do page.pad.move(0, -1) end
		for i = 1, math.min(n, 40) do
			if WowCompanionCompendium.BookList.selected() ~= i then problem("%s: the cursor at %d, wanted %d", where, WowCompanionCompendium.BookList.selected(), i) break end
			local litRows = 0
			for _, b in ipairs(shown()) do if b.lit.shown then litRows = litRows + 1 end end
			if litRows ~= 1 then problem("%s: %d rows lit", where, litRows) end
			-- each row its own identity (luagame.rows)
			local twice = ROWS_ONE(WowCompanionCompendium.BookList.items(), where)
			if twice then problem("%s", twice) end
			local w = want(under())
			if w and lit() ~= w then problem("%s: %s chosen, %d lit pins, it stands at %d", where, under().key, lit(), w) end
			page.pad.move(0, 1)
		end
	end
	if not press then return end
	-- every row pressed (cross in, circle out)
	local before, id = held(), p.id
	for i = 1, math.min(n, 30) do
		local item = WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[i]]
		if item and (item.kind=="field" or item.kind=="command") then
			-- a row's one action (the search box's typing) is no place: Find's own test types
		elseif MOUSE then
			-- (a row out of view is scrolled to, as the wheel would, and clicked)
			if not WowCompanionCompendium.BookList.painted()[i] then WowCompanionCompendium.BookList.setScroll(WowCompanionCompendium.BookList.slotOf()[i].top) end
			local b = WowCompanionCompendium.BookList.painted()[i]
			if not b then problem("%s: stop %d not painted once scrolled to", where, i) break end
			b.scripts.OnClick(b, "LeftButton")
		else
			WowCompanionCompendium.BookList.choose(i)
			page.pad.crossDown()
		end
		local it = nav:Top().place.id ~= id and nav:Under() and nav:Under().cursor
		frames(1)
		if nav:Top().place.id ~= id then
			depthSeen = math.max(depthSeen, nav:Depth())
			trail(where .. " > " .. C.BookPlaces.name(nav:Top().place))
			if nav:Top().place.kind == "thing" then thingPage(where .. " > " .. C.BookPlaces.name(nav:Top().place)) end
			if not page.pad.circle then problem("%s: no circle back from %s", where, C.BookPlaces.name(nav:Top().place))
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
page:Show()
frames(3)
-- the page at the three window sizes with the controller, the default with the mouse
local SIZES = { { false, 740, 400 }, { false, 530, 254 }, { false, 950, 600 }, { true, 740, 400 } }
local function size(w, h)
	page.w, page.h = w, h
	UI.page.host.head.w, UI.chipBar.w, UI.body.w, UI.body.h, UI.shift.w, UI.shift.h = w, w, w, h - 48, w, h - 48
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
	-- the chips Style.PANEL_PAD under the page's top, the body as far under them
	if not (body and body[2] == -(UI.chipBar:GetHeight() + 2 * WC.Style.PANEL_PAD)) then
		problem("%s: the body at %s under chips %d tall", where, tostring(body and body[2]), UI.chipBar:GetHeight())
	end
	return UI.chipBar:GetHeight()
end
local function bookSet() local p = nav:Top().place return p.set or p.kind end
for _, pass in ipairs(SIZES) do
	MOUSE = pass[1]
	size(pass[2], pass[3])
	for i = 1, #WowCompanionCompendium.BookModes do
		WowCompanionCompendium.BookMode(i)
		frames(1)
		local where = ("%s %dx%d, %s"):format(MOUSE and "mouse" or "controller", pass[2], pass[3], bookSet() .. ":" .. tostring(nav:Top().filter))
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
for i = 1, #WowCompanionCompendium.BookModes do
	WowCompanionCompendium.BookMode(i)
	frames(1)
	tallest = math.max(tallest, chipsFit("narrow 200, " .. bookSet()) or 0)
end
if tallest <= WC.Style.CHIP_H then problem("narrow 200: no list's chips took a second line (%d tall)", tallest) end
size(740, 400)
if depthSeen < 2 then problem("no place deeper than a list was reached") end
-- a creature's and an object's How we know (where its loot's counts went, the design of 2026-12-08:
-- the page names what it drops, its counts and rates a level down): the cursor down every row, the
-- preview drawn for each (a rate's interval)
do
	local facts, picks = C.BookStore.catalogue, {}
	for id, e in pairs(facts.npcs) do
		if not e.unseen and id % 2 == 0 and C.BookLootModel.killWorth(id) and (not picks.npc or id < picks.npc) then picks.npc = id end
	end
	for id, e in pairs(facts.objects) do
		if not e.unseen and #C.BookLootModel.lootCountSections(e) > 0 and (not picks.object or id < picks.object) then picks.object = id end
	end
	for side, id in pairs(picks) do
		UI.push(C.BookPlaces.thing(side .. "known:" .. id))
		frames(1)
		thingPage(side .. "known:" .. id)
		for i = 1, #WowCompanionCompendium.BookList.stops() do WowCompanionCompendium.BookList.choose(i) frames(1) end
		while nav:Depth() > 1 do UI.pop() end
	end
end
-- Home: the doors and the needs' tiles; across the tiles left and right, the doors up and down
WowCompanionCompendium.BookMode(#WowCompanionCompendium.BookModes)
frames(1)
settle("home")
if nav:Depth() ~= 1 then problem("home: depth %d", nav:Depth()) end
local tiles = 0
for _, b in ipairs(shown()) do if b.entry.tile then tiles = tiles + 1 end end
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
	local it = b.entry
	if it.tile and it.pick.fact then
		local best, _, _, near = C.BookListModel.nearest(it.pick)
		if not best and near then
			if not (it.unchecked and it.e == near.e and (it.right or ""):find("^%?")) then
				problem("home: the %s tile says %q with %s unchecked here", it.pick.key, tostring(it.right), tostring(near.e.npc or near.e.object))
			end
			WowCompanionCompendium.BookList.choose(b.stop)
			frames(1)
			local said = {}
			for _, f in ipairs(WowCompanionCompendium.BookPreview.facts()) do if f.shown and f.text then said[#said + 1] = f.text end end
			said = table.concat(said, "|")
			if not said:find("Nearest unchecked: ", 1, true) or not said:find(B.FACTS[it.pick.fact].check, 1, true) then
				problem("home: the %s tile's preview says %q, not the nearest unchecked and what would check it", it.pick.key, said)
			end
			UNCHECKED_TILE = (UNCHECKED_TILE or 0) + 1
		end
	end
end
if WEST and not UNCHECKED_TILE then problem("home: no tile showed the nearest unchecked (the planted shop's repair is unknown)") end
-- Regression: an NPC (60) and an object (61) seen ONLY while a calendar event (141) was active and
-- later walked past outside that event must NEVER be guessed holiday-exclusive: they keep normal
-- distance in lists, have no Holiday fact, and BookGuide steers to them normally.
if WEST then
	if C.Places.When or C.BookFormat.during then
		problem("holiday: holiday-guessing APIs still exist (When=%s, during=%s)", tostring(C.Places.When), tostring(C.BookFormat.during))
	end
	local pmap, px, py = C.BookFormat.player()
	for _, case in ipairs({
		{ e = C.BookStore.catalogue.npcs[60], key = "npc:60", name = "Event creature" },
		{ e = C.BookStore.catalogue.objects[61], key = "object:61", name = "Event object" },
	}) do
		local e = case.e
		if not e then
			problem("holiday regression: planted %s missing from catalogue", case.key)
		else
			local row = C.BookPlaces.thingRow(e, MAP, pmap == MAP, px, py)
			if not row or row.distance == nil or (row.right or ""):find("only during", 1, true) or (row.sub or ""):find("during ", 1, true) then
				problem("holiday regression: %s row lost distance or guessed holiday (right=%q, sub=%q, dist=%s)",
					case.key, tostring(row and row.right), tostring(row and row.sub), tostring(row and row.distance))
			end
			local placed = C.BookStore.placeOf(e, MAP, "test")
			for _, f in ipairs(C.BookEntityModel.thingFactRows({ e = e, map = MAP }, placed)) do
				if f[1] == "Holiday" then
					problem("holiday regression: %s emitted guessed Holiday fact %q", case.key, tostring(f[2]))
				end
			end
			WowCompanionCompendium.BookGuide.start({ e = e, map = MAP, key = case.key, name = case.name })
			if not (WowCompanionCompendium.BookGuide.cur and WowCompanionCompendium.BookGuide.cur.key == case.key) then
				problem("holiday regression: guide refused to steer to %s after calendar event ended", case.key)
			end
			WowCompanionCompendium.BookGuide.stop()
		end
	end
end
for _, b in ipairs(shown()) do
	if b.entry.tile then
		-- its line read first: choosing it may scroll, and the frame then shows another row
		local line = b.line
		WowCompanionCompendium.BookList.choose(b.stop)
		page.pad.move(1, 0)
		local now = shown()[WowCompanionCompendium.BookList.selected()]
		if now and now.entry.tile and now.line ~= line then problem("home: right from a tile left its line") end
		break
	end
end
-- a trail too long for its band folds its middle, never the first or the current
do
	WowCompanionCompendium.BookMode(1)
	frames(1)
	for _ = 1, 3 do
		for i = 1, #WowCompanionCompendium.BookList.stops() do
			local it = WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[i]]
			if it.dest and it.dest.place.id ~= nav:Top().place.id then
				WowCompanionCompendium.BookList.choose(i)
				page.pad.crossDown()
				frames(1)
				break
			end
		end
	end
	if nav:Depth() >= 3 then
		local was = UI.page.host.head.w
		UI.page.host.head.w = 160
		WowCompanionCompendium.BookRedraw()
		local folded = false
		for _, b in ipairs(UI.header.trail.buttons) do if b.shown and b.text.text:find("^%d+ more$") then folded = true end end
		if not folded then problem("a trail of %d in 160 did not fold", nav:Depth()) end
		trail("folded")
		UI.page.host.head.w = was
		WowCompanionCompendium.BookRedraw()
	end
end
-- The Map: More on a list offers it (the same set drawn on the ground, the trail one deeper);
-- the d-pad steps to a thing in that direction; cross opens its page, circle comes back to the Map
-- on the same thing, circle again to the list with its cursor on that thing (one cursor); on the
-- Unwalked goes to the nearest unwalked ground, its band saying so; the fog drawn where any is
do
	WowCompanionCompendium.BookMode(1)
	frames(1)
	settle("map")
	local listId = nav:Top().place.id
	assert(BOOK_VERB(page, "Map"))()
	frames(1)
	if nav:Top().place.kind ~= "map" then problem("Nearby's Map entry did not open")
	else
		stopShown("the Map")
		trail("map")
		local set = WowCompanionCompendium.BookMap.stops() or {}
		local chosen = WowCompanionCompendium.BookMap.chosen()
		if #set > 0 and not chosen then problem("the Map chose nothing of %d things", #set) end
		if chosen then
			local w = want(chosen)
			if w and lit() ~= w then problem("the Map: %s chosen, %d lit pins, it stands at %d", chosen.key, lit(), w) end
			local c0 = chosen.placed and C.BookStore.anchor(chosen.placed,chosen.map)
			for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
				local was = WowCompanionCompendium.BookMap.chosen()
				local a = C.BookStore.anchor(was.placed,was.map)
				page.pad.move(d[1], d[2])
				local now = WowCompanionCompendium.BookMap.chosen()
				if now ~= was then
					MAPSTEPS = (MAPSTEPS or 0) + 1
					local b = C.BookStore.anchor(now.placed,now.map)
					local vx, vy = b.x - a.x, b.y - a.y
					local len = math.sqrt(vx * vx + vy * vy)
					if len > 0 and (vx * d[1] + vy * d[2]) / len < 0.5 - 1e-9 then problem("the Map: a step %d,%d went to a thing off that way", d[1], d[2]) end
				end
			end
			local key = WowCompanionCompendium.BookMap.chosen().key
			page.pad.crossDown()
			frames(1)
			if nav:Top().place.kind ~= "thing" then problem("cross on the Map's thing opened no page") end
			page.pad.circle()
			frames(1)
			if nav:Top().place.kind ~= "map" or WowCompanionCompendium.BookMap.chosen().key ~= key then problem("back to the Map, the thing chosen was lost") end
			page.pad.circle()
			frames(1)
			if nav:Top().place.id ~= listId then problem("circle from the Map did not go back to the list") end
			if not (under() and under().key == key) then problem("back from the Map, the list's cursor not on %s (on %s)", key, tostring(under() and under().key)) end
			assert(BOOK_VERB(page, "Map"))()
			frames(1)
		end
		if nav:Top().place.kind == "map" then
			assert(BOOK_VERB(page, "Unwalked"))()
			frames(1)
			if WowCompanionCompendium.BookMap.ground() then
				GROUNDED = true
				local said
				for _, f in ipairs(WowCompanionCompendium.BookPreview.facts()) do if f.shown and type(f.text) == "string" and f.text:find("Ground never walked", 1, true) then said = true end end
				if not said then problem("the Map's unwalked ground: its band does not say so") end
				local fog = 0
				for _, f in ipairs(FRAMES) do if f.shown and rawget(f, "parent") == WowCompanionCompendium.BookMap.fog then fog = fog + 1 end end
				if fog == 0 then problem("the Map has unwalked ground and no fog") end
				page.pad.square()
				if not WC.Aim.Holds("compendium", ("ground:%d:%d"):format(MAP, WowCompanionCompendium.BookMap.ground().cell)) then problem("square on unwalked ground aimed at nothing") end
				WC.Aim.Release("compendium")
			end
		end
	end
end
-- The preview's map eases from one framing to the next (the player, 2026-12-04: it "jerks / steps
-- discretely"): from one thing to another of this map, at 60 frames a second, the centre and scale
-- each approach their target without passing it, the ease done within a second and its frame then
-- running nothing (no work at rest)
local E = WowCompanionCompendium.BookMap.E
WowCompanionCompendium.BookMode(1)
frames(2)
settle("an ease")
local a, b
for i, idx in ipairs(WowCompanionCompendium.BookList.stops()) do
	local it = WowCompanionCompendium.BookList.items()[idx]
	if it.e and it.map == MAP and it.placed and #it.placed.spots > 0 then
		if not a then a = i
		elseif not b and math.abs(it.placed.spots[1].x - WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[a]].placed.spots[1].x) > 20 then b = i end
	end
end
if a and b then
	WowCompanionCompendium.BookList.choose(a)
	rest()
	local initial = E.cur
	local x, y, px = initial.cx, initial.cy, initial.px
	WowCompanionCompendium.BookList.choose(b)
	local cur, target = E.cur, E.target
	if not (cur and target) then problem("an ease: no framing")
	else
		local function gaps() return target.cx - cur.cx, target.cy - cur.cy, math.log(target.px / cur.px) end
		local gx, gy, gp = gaps()
		local steps = 0
		while E.easing and steps < 600 do
			WC.Motion.Step(1 / 60)
			steps = steps + 1
			local nx, ny, np = gaps()
			for _, pair in ipairs({ { gx, nx, "centre x" }, { gy, ny, "centre y" }, { gp, np, "scale" } }) do
				if math.abs(pair[2]) > math.abs(pair[1]) + 1e-9 or pair[1] * pair[2] < -1e-12 then
					problem("an ease: the %s went from %.4f to %.4f off its target", pair[3], pair[1], pair[2])
				end
			end
			gx, gy, gp = nx, ny, np
		end
		if E.easing then problem("an ease still running after %d frames", steps)
		elseif steps == 0 and (x ~= target.cx or y ~= target.cy or px ~= target.px) then problem("an ease: a new framing was shown at once")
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
	WowCompanionCompendium.BookList.choose(a)
	rest()
	local s = WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[a]].placed.spots[1]
	local mm = C.Map(MAP)
	local was = C_Map.GetPlayerMapPosition
	local px = s.x + 60
	local function at() return { x = px / mm.w, y = s.y / mm.h } end
	C_Map.GetPlayerMapPosition = function(map) if map == MAP then return at() end end
	local function tick() page.scripts.OnUpdate(page, 1 / 60) WC.Motion.Step(1 / 60) end
	tick()
	local held = 0
	for _ = 1, 30 do
		px = px + 0.25
		tick()
		-- the target this frame is the one the page's own full redraw would set for where the player is now
		local _, t1 = E.cur, E.target
		local c1 = t1 and { t1.cx, t1.cy, t1.px }
		UI.drawShown()
		local _, t2 = E.cur, E.target
		if c1 and t2 and (c1[1] ~= t2.cx or c1[2] ~= t2.cy or c1[3] ~= t2.px) then held = held + 1 end
	end
	if held > 0 then problem("walking: the preview's target lagged the player on %d of 30 frames (it steps)", held) end
	local n = 0
	while E.easing and n < 120 do tick() n = n + 1 end
	if E.easing then problem("walking: the ease still running %d frames after the player stopped", n) end
	C_Map.GetPlayerMapPosition = was
	frames(2)
end
-- The slide: a push comes in from the right, a pop from the left, over a few frames, ending still;
-- a change of filter does not slide
do
	WowCompanionCompendium.BookMode(1)
	frames(1)
	local it
	for i = 1, #WowCompanionCompendium.BookList.stops() do
		if WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[i]].dest then WowCompanionCompendium.BookList.choose(i) it = true break end
	end
	if it then
		page.pad.crossDown()
		local s = UI.motion
		local first = UI.shift.ox
		if not (s:IsActive() and first and first > 0) then problem("a push did not slide in from the right")
		else
			for _=1,9 do WC.Motion.Step(1/60) end
			if s:IsActive() or UI.shift.ox ~= 0 then problem("the slide did not end still") end
		end
		page.pad.circle()
		if not s:IsActive() or UI.shift.ox >= 0 then problem("a pop did not slide") end
		for _=1,9 do WC.Motion.Step(1/60) end
		if UI.model.chips then
			page.pad.move(1, 0)
			if s:IsActive() then problem("a change of filter slid") end
		end
	end
end
-- A creature never seen before, recorded while the cursor is on a row: the cursor stays on it
WowCompanionCompendium.BookMode(1)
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
for _, idx in ipairs(WowCompanionCompendium.BookList.stops()) do if WowCompanionCompendium.BookList.items()[idx].e and WowCompanionCompendium.BookList.items()[idx].e.npc then creatures = creatures + 1 end end
local before = C.BookStore.solves
for _ = 1, 10 do
	for _, idx in ipairs(WowCompanionCompendium.BookList.stops()) do
		local e = WowCompanionCompendium.BookList.items()[idx].e
		if e and e.npc then
			for _ = 1, 5 do HARVEST_ON({ kind = "unit", via = "plate", npc = e.npc, map = MAP, x = 400, y = 600, reaction = 5 }) end
		end
	end
	frames(1)
end
settle("churn")
local solves = C.BookStore.solves - before
CHURN = ("%d solves for %d creatures over 10 frames of 5 records each"):format(solves, creatures)
if solves > creatures * 11 + 5 then problem("churn: %s", CHURN) end
-- A live record of every creature listed while the cursor is on a row: the rows before stay as
-- they were, the cursor on its thing
WowCompanionCompendium.BookMode(1)
frames(1)
settle("live")
if #WowCompanionCompendium.BookList.stops() > 0 then
	WowCompanionCompendium.BookList.choose(#WowCompanionCompendium.BookList.stops())
	local cur = under().key
	local was = keys()
	for _, idx in ipairs(WowCompanionCompendium.BookList.stops()) do
		local e = WowCompanionCompendium.BookList.items()[idx].e
		if e and e.npc then HARVEST_ON({ kind = "unit", via = "plate", npc = e.npc, map = MAP, x = 400, y = 600, reaction = 5 }) end
	end
	frames(3)
	local now = keys()
	if now:sub(1, #was) ~= was then problem("a live record moved the list: %s, was %s", now, was) end
	if under().key ~= cur then problem("a live record moved the cursor off %s", cur) end
end
-- The guide (square): at a thing of one spot it lets go once the player stands within a window's
-- reach of it, and a step short of that reach it holds. A thing whose place is being found again (a
-- record of it since: the row says the old place meanwhile, never waited on) is not one known to have
-- one spot: its place found again may hold more
local m = C.Map(MAP)
local aimedOne
for i = 1, #WowCompanionCompendium.BookModes do
	WowCompanionCompendium.BookMode(i)
	frames(1)
	settle("an aim")
	for s, idx in ipairs(WowCompanionCompendium.BookList.stops()) do
		local r = WowCompanionCompendium.BookList.items()[idx]
		local current = not (r.e and r.e.npc and C.BookStore.stale[r.e.npc .. ":" .. MAP])
		if not aimedOne and current and r.e and r.map == MAP and r.placed and #r.placed.spots == 1 and #C.Book.Apart(r.placed) == 0 and not r.placed.weak then aimedOne = s end
	end
	if aimedOne then break end
end
if aimedOne then
	WowCompanionCompendium.BookList.choose(aimedOne)
	local r = under()
	local key = (r.e.npc and "npc:" .. r.e.npc) or "object:" .. r.e.object
	local s = r.placed.spots[1]
	local was = C_Map.GetPlayerMapPosition
	local function stand(dx)
		C_Map.GetPlayerMapPosition = function(map) if map == MAP then return { x = (s.x + dx) / m.w, y = s.y / m.h } end end
		frames(2)
	end
	-- Pins alone cannot certify a floor, even at the final spot.
	stand(C.Places.WINDOW + 3)
	SAID = {}
	page.pad.square()
	assert(WC.Aim.Holds("compendium", key))
	stand(0)
	assert(WC.Aim.Holds("compendium", key))
	for _, t in ipairs(SAID) do assert(not t:find("you're there", 1, true)) end
	local arrived = WC.Aim.Arrived
	WC.Aim.Arrived = function(owner, id) return owner=="compendium" and id==key end
	frames(1)
	WC.Aim.Arrived = arrived
	assert(not WC.Aim.Holds("compendium", key) and SAID[#SAID]:find("you're there", 1, true))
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
-- its area (T.Occupancy's kept answer): the arrow at the warmest square looked at C.BookFormat.OCC_EMPTY times or
-- more (a tie the nearest), the line saying here and there; reaching each square goes on
-- to the next warmest; none left, its nearest ground never looked at, with the Crown handed to the arrow
-- and the done mark by the square just gone to. At a thing of several spots (planted creature 13, spoken to at
-- two places far apart): the nearest first, then the other once the first is reached, then let go.
do
	local GD = WowCompanionCompendium.BookGuide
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
	local e4 = C.BookStore.catalogue.npcs[4]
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
						local counts = { { 6, 10 }, { 4, 10 }, { 4, 10 }, { 5, C.BookFormat.OCC_EMPTY - 5 }, { 0, 30 } }
						local looks, there = {}, {}
						for n, q in ipairs(picked) do
							looks[q.j], there[q.j] = looks[q.j] or {}, there[q.j] or {}
							looks[q.j][q.i], there[q.j][q.i] = counts[n][2], counts[n][1]
						end
						local kept = C.Places.OccupancyKept
						local sample = { step = S, looks = looks, there = there }
						C.Places.OccupancyKept = function(f, map, id)
							if map == MAP and id == 4 then return sample, true end
							return kept(f, map, id)
						end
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
						C.Places.OccupancyKept = kept
					end
				end
			end
		end
	elseif WEST then
		problem("planted creature 4 is not known by an area alone")
	end
	local e13 = C.BookStore.catalogue.npcs[13]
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
				assert(GD.cur.target == want and not GD.cur.reached[want])
				local arrived = WC.Aim.Arrived
				WC.Aim.Arrived = function() return true end
				GD.step()
				WC.Aim.Arrived = arrived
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
-- shows its shape's inside (textures) and its edge (lines, opaque), never a disc; Heat puts its heat
-- map over it (once made, in the solver's slice) and takes it off again
-- every heat square laid lies in the ground drawn (the player, 2026-12-04: "sometimes the heat
-- map is outside of the shape")
-- whether the point x, y (yards) lies inside the edges drawn of the shapes laid (even-odd over
-- each shape's outline, as the inside is filled)
local function inEdges(x, y)
	local G = HarvestChecklist.Grid
	for _, s in ipairs(WowCompanionCompendium.BookMap.laid.shapes or {}) do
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
	local SH, G = WowCompanionCompendium.BookMap.laid, HarvestChecklist.Grid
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
	local SH = WowCompanionCompendium.BookMap.laid
	local at
	for i = 1, #WowCompanionCompendium.BookModes do
		WowCompanionCompendium.BookMode(i)
		frames(1)
		settle("a shape")
		for s, idx in ipairs(WowCompanionCompendium.BookList.stops()) do
			local r = WowCompanionCompendium.BookList.items()[idx]
			if r.e and r.e.npc == 4 and r.map == MAP and r.placed and #C.Book.Apart(r.placed) > 0 then at = s end
		end
		if at then break end
	end
	if at then
		WowCompanionCompendium.BookList.choose(at)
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
		local heat = BOOK_VERB(page, "Heat")
		if not heat then problem("no Heat in More")
		else
			-- made in what is left of a frame's slice after the page's own work: frames at the game's pace
			heat()
			for _ = 1, 600 do
				frames(1, 1 / 60)
				if ((SH.counts or {}).heats or 0) > 0 then break end
			end
			if ((SH.counts or {}).heats or 0) == 0 then problem("Heat put no heat map over planted creature 4's area") end
			heatInside("planted creature 4")
			-- the preview names the counts behind it: where it was most, of how many looks
			local most = false
			for _, f in ipairs(WowCompanionCompendium.BookPreview.facts()) do
				if f.shown and type(f.text) == "string" and f.text:find("^Heat: %d+ of %d+ looks$") then most = true end
			end
			if not most then problem("the heat map's preview does not say its counts (there of looks)") end
			for _, f in ipairs(WowCompanionCompendium.BookPreview.facts()) do
				if f.shown and type(f.text) == "string" and f.text:find("^Grey:") then problem("empty squares shifted the preview") end
			end
			assert(BOOK_VERB(page, "Heat") and not page.pad.stick)
			heat()
			frames(1)
			if ((SH.counts or {}).heats or 0) ~= 0 then problem("Heat again left the heat map on") end
		end
	elseif WEST then
		problem("planted creature 4's area is not listed apart from a spot")
	end
end
-- Missing terrain, a pending read and a known empty tile are distinct.
if WALK then
	local Src = HarvestChecklist.Sources
	local was, origin, has = Src.Ground, C.Game.MapOrigin, Src.HasGround
	C.Game.MapOrigin = function() end
	assert(C.Ground(MAP, 0, 0, 1)==nil)
	C.Game.MapOrigin = origin
	Src.HasGround = function() return false end
	assert(C.Ground(MAP, 0, 0, 1)==nil)
	Src.HasGround = has
	Src.Ground = function() return nil end
	local ground, pending = C.Ground(MAP, -90000, -90000, 1)
	assert(ground==nil and not pending)
	Src.Ground = function() return true end
	ground, pending = C.Ground(MAP, 0, 0, 1)
	assert(ground==nil and pending)
	Src.Ground = function(_, x, y) return false, x - 1, y - 1, 2, 1 end
	if C.Ground(MAP, -80000, -80000, 1) ~= false then problem("a tile the walking maps hold nothing on is ground") end
	Src.Ground = was
end
-- A creature's own page shows where it may be whatever row the cursor is on, unless the row is a
-- thing with a place of its own or an item's price chart (the cursor's thing, else the page's
-- thing), and while a reader is busy the whole time: Bounty Hunter Kolark's page never made his tiers
-- in Orgrimmar, live, 2026-12-05, its slice taking only what the readers left. Planted creature 7
-- moves, so its page's preview lays its Weakly ground, made from scratch, with a reader that never
-- finishes spending every frame's slice
do
	local e7 = C.BookStore.catalogue.npcs[7]
	local p7 = e7 and C.BookStore.placeOf(e7, MAP)
	if p7 and p7.moved then
		local busy = { words = "Busy", pending = function() return false end, progress = function() return 0, 1 end,
			work = function()
				local t = debugprofilestop()
				while debugprofilestop() - t < 6 do end
				return false
			end }
		table.insert(C.BookStore.loading.R, 1, busy)
		-- unmade in its answer and in the geometry the map draws (held strongly while the page asks for it)
		for _, p in ipairs({ p7, C.BookStore.places["7:" .. MAP] or p7 }) do p.tiers, p.sure, p.weak = nil, nil, nil end
		UI.push(C.BookPlaces.thing("npc:7"))
		frames(1)
		for s = 1, math.max(1, #WowCompanionCompendium.BookList.stops()) do
			if #WowCompanionCompendium.BookList.stops() > 0 then WowCompanionCompendium.BookList.choose(s) end
			local it = WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[s] or 0]
			frames(1, 1 / 60)
			local own = (it and it.e and it.map and it.e ~= e7) or WowCompanionCompendium.BookPreview.chart():IsShown()
			if not own then
				local shown = false
				for _ = 1, 3000 do
					frames(1, 1 / 60)
					local pl = C.BookStore.placeOf(e7, MAP)
					for _, w in ipairs(WowCompanionCompendium.BookMap.laid.want or {}) do
						-- its Weakly ground drawn, or the map's one shape holding it (BookMap's WowCompanionCompendium.BookMap.WHERE)
						local k = w.layer.key
						if pl and pl.weak and w.layer.done and (k == pl.weak or (k.rows and C.Grid.ShapeWithin(pl.weak, k))) then shown = true end
					end
					if shown then break end
				end
				if not shown then
					problem("creature 7's page, row %d (%s): its preview never shows where it may be", s, tostring(it and (it.name or it.key)))
				end
			end
		end
		for i, r in ipairs(C.BookStore.loading.R) do
			if r == busy then table.remove(C.BookStore.loading.R, i) break end
		end
		page.pad.circle()
		frames(2)
	end
end
-- Activate Home's Search row, then check indexed words, partial names, ranked results,
-- and return to Home's needs. Native focus and optional keyboard lifecycle have their own fixture.
do
	local FX, F = C.BookIndex, C.Find
	WINDOW = CreateFrame("Frame")
	local findMode
	for i = 1, #WowCompanionCompendium.BookModes do if WowCompanionCompendium.BookModes[i].home then findMode = i end end
	local function box() for _, b in ipairs(shown()) do if b.entry.kind=="field" then return b end end end
	-- the words typed, then the frames their scoring takes (a slice a frame, C.BookStore.searchWork): the rows
	-- shown meanwhile are the last search's whole, never emptied (a list scored in parts)
	local function type_(text)
		if not (UI.editor.typing and UI.editor.box:IsVisible()) then return problem("find: cannot type %q without the editor", text) end
		UI.editor.box:SetText(text)
		UI.editor.box.scripts.OnTextChanged(UI.editor.box)
		frames(1)
		local n = 0
		while (FX.job or FX.regrow or not FX.built) and n < 400 do
			if #WowCompanionCompendium.BookList.stops() < 1 then problem("find: typing %q emptied the list while it was scored", text) end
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
		WowCompanionCompendium.BookMode(findMode)
		frames(1)
		settle("find")
		local where = ("find %dx%d"):format(sz[1], sz[2])
		local b = box()
		if not b then problem("%s: no search row", where) break end
		WowCompanionCompendium.BookList.choose(b.stop)
		page.pad.crossDown()
		frames(1)
		if not (UI.editor.typing and UI.editor.box:IsVisible()) then problem("%s: Cross did not open the Search editor", where) break end
		if bookSet() ~= "home" then problem("%s: the search pushed a place (%s)", where, tostring(bookSet())) end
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
					if not (cur and cur.kind=="field") then problem("%s: typing %q moved the cursor off the search row", where, q) end
					local prev, n = nil, 0
					WowCompanionCompendium.BookList.layAll() -- (the list laid to its foot, as a walk down it lays it)
					for _, idx in ipairs(WowCompanionCompendium.BookList.stops()) do
						local r = WowCompanionCompendium.BookList.items()[idx]
						if r.dest then
							n = n + 1
							if not FX.hits[r.dest.place.key] then problem("%s: %s listed for %q, no match", where, r.key, q) end
							if prev and F.Before(r, prev) then problem("%s: for %q, %s listed after %s, ranked before it", where, q, r.key, prev.key) end
							prev = r
						end
					end
					if FX.n > FX.SHOWN then
						local more
						for _, it in ipairs(WowCompanionCompendium.BookList.items()) do if it.key == "page:1" and it.action and it.action.fn then more = true end end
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
			for _, it in ipairs(WowCompanionCompendium.BookList.items()) do if it.note == "0 matches" then said0 = true end end
			if not said0 then problem("%s: no word indexed, %q typed, and the list does not say 0 matches", where, "zz") end
		end
		local kept = FX.query
		-- the window closed with the box up: the box goes with its row, the words kept
		page.shown = false
		frames(1)
		if UI.editor.typing or UI.editor.box.shown or FX.query ~= kept then problem("%s: the box stayed, or lost the words, when the window closed", where) end
		page.shown = true
		frames(1)
		page.pad.crossDown()
		if not UI.editor.typing then problem("%s: Search did not reopen for Enter", where) end
		UI.editor.box.scripts.OnEnterPressed(UI.editor.box)
		frames(1)
		if UI.editor.typing or FX.query ~= kept or UI.editor.box.shown then problem("%s: letting the box go lost the words or left the box", where) end
		if bookSet() ~= "home" then problem("%s: the matches are not on Home", where) end
		if kept ~= "" then
			page.pad.circle()
			frames(1)
			if FX.query ~= "" then problem("%s: circle left the words %q", where, FX.query) end
			local doors
			for _, it in ipairs(WowCompanionCompendium.BookList.items()) do if it.key == "home:here" then doors = true end end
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
	WowCompanionCompendium.BookMode(findMode)
	frames(1)
	local b = box()
	if not b then problem("find, mouse: no search row") else
		b.scripts.OnClick(b, "LeftButton")
		if not UI.editor.typing then problem("find, mouse: a click on the search row did not type") end
		type_("a")
		UI.editor.box.scripts.OnEscapePressed(UI.editor.box)
		frames(1)
		if UI.editor.typing or FX.query ~= "" then problem("find, mouse: Escape left %q", FX.query) end
	end
	MOUSE = false
	frames(1)
	-- the needs (Home's tiles): each a List of exactly what answers it; circle back to it
	WowCompanionCompendium.BookMode(findMode)
	frames(1)
	for _, p in ipairs(FX.PICKS) do
		FX.SetHomePick(1,p.key)
		WowCompanionCompendium.BookMode(findMode)
		frames(1)
		local at
		for s, idx in ipairs(WowCompanionCompendium.BookList.stops()) do if WowCompanionCompendium.BookList.items()[idx].pick == p then at = s end end
		-- each thing answers a need yes, no, or is unchecked (a fact of it no record has said, Book's
		-- B.FACTS): the need's list holds the yeses, then under "Not checked yet" the unchecked, each
		-- saying what would check it; never an empty list while either is there
		local n, want_ = 0, {}
		for _, t in ipairs({ C.BookStore.catalogue.npcs, C.BookStore.catalogue.objects }) do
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
			WowCompanionCompendium.BookList.choose(at)
			local key = under().key
			page.pad.crossDown()
			frames(1)
			settle("pick " .. p.key)
			local got, head = 0, nil
			for _, r in ipairs(WowCompanionCompendium.BookList.items()) do
				if r.heading then head = r.heading end
				if r.e then
					got = got + 1
					local a = want_[(r.e.npc and "npc:" .. r.e.npc) or "object:" .. r.e.object]
					if not a then problem("find: %s under the %s need", r.key, p.key)
					elseif (a == "unchecked") ~= ((head or ""):find("^Not checked yet") ~= nil) then
						problem("find: %s (%s) under %s in the %s need", r.key, a, tostring(head), p.key)
					elseif a == "unchecked" and not (r.right or ""):find("^" .. (p.key == "profession" and "open its lessons" or p.sells and "open its shop" or B.FACTS[p.fact].check:lower())) then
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
if longSections == 0 and WEST then problem("no long reference section was drawn") end
if WEST and not MAPSTEPS then problem("the Map never stepped from one thing to another") end
if WEST and not GROUNDED then problem("the Map never went to unwalked ground") end
-- a tool's link to a thing (the window design, section 1): the trail the tool's crumbs then the
-- thing, circle naming the tool's place and handing the player back to it, the Compendium at Home
-- the Chart (the window design, 2.2): an item's reads across the page, the band the read under its
-- cursor and the range's statistics, left and right the time cursor, More holds Range, up and
-- down the house, circle back to the page it came from
if WEST then
	nav:Reset()
	UI.push(C.BookPlaces.chart(101))
	frames(1)
	local said = {}
	for _, f in ipairs(WowCompanionCompendium.BookPreview.facts()) do if f.shown then said[#said + 1] = f.text end end
	local band = table.concat(said, " | ")
	if not band:find("cheapest") or not band:find("middle") then problem("the Chart's band says %s", band) end
	local was = nav:Top().read
	page.pad.move(-1, 0)
	if nav:Top().read ~= was - 1 then problem("the Chart: left did not step the time cursor back (%s to %s)", tostring(was), tostring(nav:Top().read)) end
	local range = nav:Top().range or 3
	assert(BOOK_VERB(page, "Range"))()
	if nav:Top().range == range then problem("Range kept the old range") end
	page.pad.move(0, 1)
	if nav:Top().place.house ~= "Neutral" then problem("the Chart: down went to %s, not the neutral house", tostring(nav:Top().place.house)) end
	local none = true
	for _, f in ipairs(WowCompanionCompendium.BookPreview.facts()) do if f.shown then none = false end end
	if not none and not WowCompanionCompendium.BookPreview.chart().shown then problem("the Chart: no chart drawn") end
	stopShown("the Chart")
	page.pad.circle()
	frames(1)
	if nav:Depth() ~= 1 then problem("the Chart: circle left the stack %d deep", nav:Depth()) end
end
if WEST then
	local backed = 0
	local from = { key = "test:selling", tab = "Auction", trail = { "Auction", "Sell" }, back = function() backed = backed + 1 end }
	WowCompanionCompendium.OpenFrom(from, "npc:8")
	frames(1)
	local got = {}
	for _, b in ipairs(UI.header.trail.buttons) do if b.shown then got[#got + 1] = b.text.text end end
	local said = table.concat(got, " > ")
	if said ~= "Auction > Sell > " .. C.BookPlaces.name(nav:Top().place) then problem("a tool's link: the trail says %s", said) end
	local back
	for _, p in ipairs(page.pad.prompts()) do if p[1] == "PAD2" then back = p[2] end end
	if back ~= "Sell" then problem("a tool's link: circle says %s, not the tool's place", tostring(back)) end
	page.pad.circle()
	frames(1)
	if backed ~= 1 or nav:Depth() ~= 1 then problem("a tool's link: circle handed back %d times, the stack %d deep", backed, nav:Depth()) end
	-- a crumb of the tool's hands back too
	WowCompanionCompendium.OpenFrom(from, "npc:8")
	frames(1)
	for _, b in ipairs(UI.header.trail.buttons) do if b.shown and b.text.text == "Auction" then b.scripts.OnClick(b) break end end
	frames(1)
	if backed ~= 2 or nav:Depth() ~= 1 then problem("a tool's link: its crumb handed back %d times in all, the stack %d deep", backed, nav:Depth()) end
end
page.shown = false
WINDOW = nil
return problems, views
"""


# Core's item block reads the game itself (Style.ItemTip: C_Item.GetItemInfo, the item's tooltip),
# outside the Compendium's Game.lua, by the same rule: what the game hides is unknown,
# never compared, joined or indexed. Each answer hidden in turn (the name, the level, what a vendor
# pays, the kind, the slot, the picture; the tooltip whole, its lines, a line, a line's left and right
# words, its kind and its colour and a colour's parts): no read throws, no secret
# is in the lines, and what was hidden is left out (no name: no item; no level: none said; no price:
# no "Vendors for").
HIDDEN_ITEM = r"""
local problems = {}
local S = WC.Style
local info, tip = C_Item.GetItemInfo, C_TooltipInfo.GetHyperlink
RED_FONT_COLOR = RED_FONT_COLOR or { r = 1, g = 0.125, b = 0.125 }
-- the tooltip with colours, as the game's lines carry them (a requirement not met in its red)
local function coloured()
	local data = tip("item:159", nil, nil, true)
	for i, line in ipairs(data.lines) do
		line.leftColor = line.leftText:find("^Requires") and { r = RED_FONT_COLOR.r, g = RED_FONT_COLOR.g, b = RED_FONT_COLOR.b } or { r = 1, g = 1, b = 1 }
		-- a red that is not the game's own (a hair off it) is no requirement's
		if line.leftText:find("^%+5 Agility") then line.leftColor = { r = RED_FONT_COLOR.r, g = RED_FONT_COLOR.g + 0.005, b = RED_FONT_COLOR.b } end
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
if not (whole[1] and whole[1].left == "Claimed Cloth" and tostring(whole.kind):find("Item Level 25", 1, true) and has(whole, "Vendors for")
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
	if i == 11 and has(lines, "Vendors for") then problems[#problems + 1] = what .. ": a price said" end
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
C_Item.GetItemInfo, C_TooltipInfo.GetHyperlink = info, tip
return problems
"""

CLAIMS_CHECK = AIM_PROVIDER + r"""
local C = HarvestChecklist
local UI, B = WowCompanionCompendium.BookUI, C.Book
local problems = {}
local function problem(...) problems[#problems + 1] = string.format(...) end
local function frames(n)
	for _ = 1, n do TICK(0.6) end
end
-- a page's sections once what they are made of is made: an item's ways (its page's Get it, a way's
-- level, How we know) are made a slice at a time in the background (C.BookItemModel.itemWays)
function SECTIONS_MADE(key) -- (a global: the chunk is at its 200 locals)
	local side, id = key:match("^(%a+):(%d+)$")
	id = tonumber(id)
	if id and (side == "item" or side == "known" or C.BookPlaces.GET_SIDE[side]) then
		for _ = 1, 2000 do
			if C.BookItemModel.itemWays(id) then break end
			frames(1)
		end
	end
	return C.BookListModel.sectionsOf(key)
end
BOOKPAGE:Show()
for _ = 1, 600 do
	frames(1)
	if C.BookStore.claimsReady() and not C.BookStore.finding() then break end
end
if not C.BookStore.claimsReady() then problem("claims never folded") end
local book = C.BookStore.book
local v, w, s8 = C.BookStore.catalogue.npcs[900], C.BookStore.catalogue.npcs[901], C.BookStore.catalogue.npcs[8]
if not (v and v.unseen and B.KindOf(v) == "vendor") then problem("claimed vendor 900: unseen %s kind %s", tostring(v and v.unseen), tostring(v and B.KindOf(v))) end
if not (w and w.unseen and B.KindOf(w) == "creature") then problem("claimed wolf 901: unseen %s kind %s", tostring(w and w.unseen), tostring(w and B.KindOf(w))) end
if not (s8 and not s8.unseen and s8.claims) then problem("seen vendor 8: unseen %s, claims %s", tostring(s8 and s8.unseen), tostring(s8 and s8.claims)) end
if not (v and w) then return problems end
-- its row subtly apart: Nearby holds it, its icon fainter, its name its claims'
WowCompanionCompendium.BookMode(1)
frames(2)
local row
for i, b in pairs(WowCompanionCompendium.BookList.painted()) do if b.entry and b.entry.key == "npc:900" then row = b end end
if not row then
	local keys = {}
	for i = 1, #WowCompanionCompendium.BookList.stops() do keys[#keys + 1] = tostring(WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[i]].key) end
	problem("Nearby holds no row of the claimed vendor: %s", table.concat(keys, ","))
else
	if math.abs((row.icon.alpha or 1) - 0.6) > 0.01 then problem("the claimed vendor's icon at alpha %s, not fainter", tostring(row.icon.alpha)) end
	-- Flight node 5 belongs to the Horde. The faction follows the resolved creature name.
	local want = (C.NpcNamed(900) and C.NpcName(900) or "Claimed Vendor") .. " · Horde"
	if row.entry.name ~= want then problem("the claimed vendor's row named %s, want %s", tostring(row.entry.name), want) end
end
for i, b in pairs(WowCompanionCompendium.BookList.painted()) do
	if b.entry and b.entry.key == "npc:8" and math.abs((b.icon.alpha or 1) - 1) > 0.01 then problem("a seen vendor's icon at alpha %s", tostring(b.icon.alpha)) end
end
-- pages (the design of 2026-12-08): one list a section, ours and other players' never told apart by
-- a label ("(others)" nowhere); where each came from How we know's, the page's last row
local function section(key, label)
	for _, sec in ipairs(SECTIONS_MADE(key)) do if sec.label == label then return sec end end
end
for _, key in ipairs({ "npc:900", "npc:901", "npc:8", "object:903", "quest:777", "quest:778", "getsell:159", "getdrop:159", "getopen:159", "item:2589" }) do
	for _, sec in ipairs(SECTIONS_MADE(key)) do
		if sec.label:find("(others)", 1, true) or sec.label == "Source" then problem("%s: a section %q", key, sec.label) end
	end
end
local sells = section("npc:900", "Sells")
if not sells then problem("the claimed vendor's page has no Sells") end
-- How we know last, a door to its level: plain sentences of whose records and how
-- many players' files, the Credits last (where the source's link is): never a URL as a row
local page900 = SECTIONS_MADE("npc:900")
local how = page900[#page900]
if not (how and how.label == "How we know" and how.rows[1].dest and how.rows[1].dest.place.key == "npcknown:900") then
	problem("the claimed vendor's page ends in %s", how and how.label or "nothing")
end
local known900 = SECTIONS_MADE("npcknown:900")
local said900 = {}
for _, r in ipairs(known900[1] and known900[1].rows or {}) do said900[#said900 + 1] = r.note or "" end
said900 = table.concat(said900, " / ")
-- a source named plainly and short (the player, 2026-12-11): no build or file talk on a page
for _, want in ipairs({ "You have not visited it.", "Other players read its shop (EG Link, 3+ players).",
	"Other players flew its routes (EG Link, 2+ players)." }) do
	if not said900:find(want, 1, true) then problem("the claimed vendor's How we know lacks %q: %s", want, said900) end
end
if not (known900[#known900] and known900[#known900].label == "Credits" and known900[#known900].rows[1].dest) then problem("the claimed vendor's How we know has no Credits last") end
if C.BookPlaces.thingName("npcknown:900") ~= C.BookPlaces.thingName("npc:900") .. ": how we know" then problem("the claimed vendor's How we know is called %s", C.BookPlaces.thingName("npcknown:900")) end
local gapped = false
for _, sec in ipairs(page900) do
	for _, r in ipairs(sec.rows) do if r.name == "Not visited yet" then gapped = true end end
end
if not gapped then problem("the claimed vendor's page has no visit to do") end
-- the seen vendor (a whole read of ours; other players saw one ware more): ours first, theirs our read
-- lacks last in the unseen slate, "Not on sale when you looked"; the count ours; no "in your read"
local theirs = section("npc:8", "Sells")
local last = theirs and theirs.rows[#theirs.rows]
local gone = 0
for _, r in ipairs(theirs and theirs.rows or {}) do
	if r.right == "Not on sale when you looked" then gone = gone + 1 end
	if (r.right or ""):find("in your read", 1, true) or (r.right or ""):find("confirmed", 1, true) then problem("the seen vendor's ware says %q", r.right) end
end
if not (theirs and gone == 1 and last and last.unseen and last.right == "Not on sale when you looked" and theirs.right == tostring(#theirs.rows - 1)) then
	problem("the seen vendor's Sells: %s rows, count %s, %d not on sale, last %s", theirs and #theirs.rows or 0, theirs and theirs.right or "none", gone,
		last and tostring(last.right) or "none")
end
local said8 = {}
for _, r in ipairs(SECTIONS_MADE("npcknown:8")[1].rows) do said8[#said8 + 1] = r.note or "" end
said8 = table.concat(said8, " / ")
if not said8:find("1 ware other players saw on sale here was not on sale when you looked; why is not known.", 1, true) then
	problem("the seen vendor's How we know: %s", said8)
end
local credits = SECTIONS_MADE("credits:1")
if not (credits[1] and credits[1].label:find("Efficient Games", 1, true) and credits[1].rows[1].name:find("CC BY 4.0", 1, true)) then
	problem("the Credits page: %s", credits[1] and credits[1].label or "none")
end
-- Recording: the unseen vendor a visit, the unseen wolf nothing
local function todoKeys(e)
	local out = {}
	for _, t in ipairs(B.Recording(e, nil, nil)) do out[#out + 1] = t.key end
	return table.concat(out, ",")
end
if todoKeys(v) ~= "visit" then problem("the claimed vendor's to-dos: %s", todoKeys(v)) end
if todoKeys(w) ~= "" then problem("the claimed wolf's to-dos: %s", todoKeys(w)) end
-- the wolf's place: their ground, an area, claimed (drawn at half strength)
local it = C.BookPlaces.thingRow(w, MAP, true, 500, 500)
if not (it.placed and it.placed.claimed and #it.placed.areas == 1 and #it.placed.spots == 0) then problem("the claimed wolf's place: %s", tostring(it.placed)) end
local vit = C.BookPlaces.thingRow(v, MAP, true, 500, 500)
if not (vit.placed and vit.placed.claimed and #vit.placed.spots == 1) then problem("the claimed vendor's place: %s", tostring(vit.placed)) end
-- a quest of theirs: its own page, what it asks, gives, who gives and takes it, the quest after it
local function rowsOf(key, label)
	local sec = section(key, label)
	local out = {}
	for _, r in ipairs(sec and sec.rows or {}) do out[#out + 1] = (r.key or "?") .. "=" .. (r.cols and table.concat(r.cols, "|") or r.right or "") end
	return sec, table.concat(out, ",")
end
local asks, asked = rowsOf("quest:777", "Asks")
if not (asks and #asks.rows == 2 and asked:find("Kill x3", 1, true) and asked:find("Bring x2", 1, true)) then problem("quest 777's Asks: %s", asked) end
local gives, given = rowsOf("quest:777", "Rewards")
if not (gives and given:find("item:2589", 1, true) and given:find("reward:coin", 1, true) and given:find("reward:xp=1450 XP", 1, true)) then problem("quest 777's Gives: %s", given) end
local by, byWords = rowsOf("quest:777", "Given by")
if not (by and byWords:find("npc:900", 1, true)) then problem("quest 777's Given by: %s", byWords) end
local at, atWords = rowsOf("quest:777", "Turn in to")
if not (at and atWords:find("npc:8", 1, true)) then problem("quest 777's Turn in to: %s", atWords) end
local chain, chained = rowsOf("quest:777", "Quest")
if not (chain and chained:find("cq:next=after it", 1, true)) then problem("quest 777's Quest: %s", chained) end
local _, before = rowsOf("quest:778", "Quest")
if not before:find("cq:prev:777=before it", 1, true) then problem("quest 778's Quest: %s", before) end
local q777 = SECTIONS_MADE("quest:777")
if not (q777[#q777].label == "How we know" and q777[#q777].rows[1].dest.place.key == "questknown:777") then problem("quest 777's page ends in %s", q777[#q777].label) end
local qsaid = SECTIONS_MADE("questknown:777")[1].rows
if not (qsaid[#qsaid] and qsaid[#qsaid].name == "Other players' records" and (qsaid[#qsaid].right or ""):find("^EG Link")) then problem("quest 777's How we know names no source") end
-- a quest is one row on a giver's page whatever its roles there (R16 brd: Theodora's page listed The
-- Rise of the Machines as offered to the player and again as handed in there, by other players'
-- records); its chain's next part, another quest of the same title, a row of its own
do
	local giver = { offers = { [4061] = { [C.Sources.CharacterID()] = "offer" } }, handins = {},
		claims = { offers = { [4061] = true, [4062] = true }, takes = { [4061] = true } } }
	local seen, words = {}, {}
	for _, r in ipairs(C.BookEntityModel.questRowsOf(giver)) do
		local q = r.link and r.link.quest
		if seen[q] then problem("quest %s is two rows on its giver's page", tostring(q)) end
		seen[q], words[q] = true, r.right
	end
	if words[4061] ~= "offered to you, hand-in here" or words[4062] ~= "starts here" then
		problem("a giver's quests say: 4061 %q, 4062 %q", tostring(words[4061]), tostring(words[4062]))
	end
end
-- an item: who sells it and what dropped it, theirs, each with its sample (a way's level's evidence
-- names whose)
local sold, soldWords = rowsOf("getsell:159", "Sold by (EG Link)")
if not (sold and soldWords:find("npc:900", 1, true)) then problem("item 159's Sold by (EG Link): %s", soldWords) end
local dropped, dropWords = rowsOf("getdrop:159", "Dropped by (EG Link)")
if not (dropped and dropWords:find("2 of 5|", 1, true)) then problem("item 159's Dropped by (EG Link): %s", dropWords) end
-- prices: this character's standing's first, plain, every other by its standing's name, each for its
-- stack; with no standing of this character's (or no price at it), every one named
local cost = { [4] = 30, [5] = 27, [6] = 25 }
for _, case in ipairs({ { 5, nil, "27c  Neutral 30c  Honored 25c" }, { nil, nil, "Neutral 30c  Friendly 27c  Honored 25c" },
	{ 7, nil, "Neutral 30c  Friendly 27c  Honored 25c" }, { 5, 5, "27c for 5  Neutral 30c for 5  Honored 25c for 5" } }) do
	local said = C.BookFormat.prices(cost, case[1], case[2])
	if said ~= case[3] then problem("C.BookFormat.prices at standing %s, stack %s: %s, want %s", tostring(case[1]), tostring(case[2]), tostring(said), case[3]) end
end
-- this character's standing is their own newest reaction read, never another character's nor other
-- players' (the claimed vendor's H5 is theirs)
if C.BookStore.standingWith(900) ~= nil then problem("the claimed vendor's standing %s: other players' reaction taken as ours", tostring(C.BookStore.standingWith(900))) end
if C.BookStore.standingWith(8) ~= 5 then problem("the seen vendor's standing %s, want ours, 5", tostring(C.BookStore.standingWith(8))) end
B.Add(book, { kind = "unit", via = "target", npc = 8, level = 30, reaction = 7, map = MAP, x = 520, y = 520 }, NOW + 10, "c2")
if C.BookStore.standingWith(8) ~= 5 then problem("another character's reaction to the seen vendor taken as ours: %s", tostring(C.BookStore.standingWith(8))) end
B.Add(book, { kind = "unit", via = "target", npc = 8, level = 30, reaction = 6, map = MAP, x = 520, y = 520 }, NOW + 20, "c1")
if C.BookStore.standingWith(8) ~= 6 then problem("our newer reaction to the seen vendor not taken: %s", tostring(C.BookStore.standingWith(8))) end
local _, ours = rowsOf("npc:8", "Sells")
if not ours:find("item:200=5c for 5", 1, true) then problem("the seen vendor's Sells: a ware of five %s", ours) end
if not ours:find("item:201=6c  not buyable then  starts a quest", 1, true) then problem("the seen vendor's Sells, a ware not buyable that starts a quest: %s", ours) end
-- others' ware: what it costs besides coin and its stock
local _, theirWares = rowsOf("npc:900", "Sells")
if not theirWares:find("Honored 25c for 5  2 Claimed Clam Bag  10 Honor  3 unnamed  1 unnamed  limited, at most 7", 1, true) then problem("the claimed vendor's ware, its costs and stock: %s", theirWares) end
-- an item only others' records name is found by its name, a row to its own page (Drop Tables' too)
local FX = C.BookIndex
while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
for _, case in ipairs({ { "claimed cloth", 159 }, { "wolf pelt", 2934 } }) do
	FX.search(case[1])
	-- (the first search builds the index: the item names' catalogue, then every entry)
	for _ = 1, 3000 do
		frames(1)
		if not FX.job and FX.built then break end
	end
	local found
	for _, l in ipairs(FX.top or {}) do if l.item == case[2] then found = l end end
	if not found then problem("searching %q found no item %d (%d matches)", case[1], case[2], FX.n or 0) end
	local row
	for _, it in ipairs(WowCompanionCompendium.BookList.items()) do if it.key == "item:" .. case[2] then row = it end end
	if not (row and not row.quiet and row.dest and row.dest.place.key == "item:" .. case[2]) then problem("searching %q: no row to item %d's page, or a dim one", case[1], case[2]) end
	-- its right the first way to get it, short (the item page's design, 2026-12-08)
	local short = row and C.BookRecipeModel.itemWayShort(case[2])
	if not (short and short ~= "" and short ~= "item") then problem("searching %q: item %d's first way %s", case[1], case[2], tostring(short)) end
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
local _, wares = rowsOf("npc:900", "Sells")
if not wares:find("=Neutral 30c for 5  Friendly 27c for 5  Honored 25c for 5", 1, true) then problem("the claimed vendor's Sells prices: %s", wares) end
-- a trainer only other players read: its lessons, each its needs and its prices, in the page's one
-- Teaches, never dimmed
local taught, lessons = rowsOf("npc:900", "Teaches")
if not lessons:find("cspell:2153=Leatherworking 15  Friendly 50c", 1, true) then problem("the claimed vendor's Teaches: %s", lessons) end
if not lessons:find("cspell:2094=level 34  rank 1", 1, true) then problem("the claimed vendor's Teaches, a level and a rank: %s", lessons) end
for _, r in ipairs(taught and taught.rows or {}) do if r.quiet then problem("the claimed vendor's lesson %s dimmed", r.key) end end
if not (taught and taught.right == tostring(#taught.rows)) then problem("the claimed vendor's Teaches counts %s", taught and taught.right or "none") end
-- the page's order: where it is, then what it is for, How we know last
local order900 = {}
for _, s in ipairs(SECTIONS_MADE("npc:900")) do order900[#order900 + 1] = s.label end
order900 = table.concat(order900, ",")
if not order900:find("^Where,Actions,Sells,Teaches,Services,Flies to,") or not order900:find(",How we know$") then problem("the claimed vendor's sections: %s", order900) end
local _, lured = rowsOf("getfish:159", "Fished in, Luremaster 2 (EG Link)")
if not (lured .. ","):find("ci:fishing:" .. MAP .. "|luremaster:2=1 of 3,", 1, true) then problem("item 159's Fished in, Luremaster 2 (EG Link): %s", lured) end
local _, services = rowsOf("npc:900", "Services")
if not services:find("svc:blackMarketAuctioneer", 1, true) then problem("the claimed vendor's Services: %s", services) end
local _, fished = rowsOf("getfish:159", "Fished in (EG Link)")
if not (fished .. ","):find("ci:fishing:" .. MAP .. "=2 of 6,", 1, true) then problem("item 159's Fished in (EG Link): %s", fished) end
do
local _, gave = rowsOf("quest:1", "Rewards")
for _, want in ipairs({ "reward:item:105=", "q:currency:5=x2", "q:spell:900=", "q:skill=5" }) do
	if not ("," .. gave .. ","):find("," .. want .. ",", 1, true) then problem("quest 1's Rewards lacks %s: %s", want, gave) end
end
local _, choices = rowsOf("quest:1","Choose one")
assert(choices == "reward:choice:106=,reward:choice:107=x2",choices)
local _, paid = rowsOf("questknown:1","Records")
assert(paid:find("qhow:personal=950 XP",1,true) and paid:find("160c",1,true),paid)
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
-- a type or class the game does not name: no row, never its number (Target and mark lives in Actions)
local _, ours4 = rowsOf("npc:4", "Creature")
-- (other players' type after ours where the game names none; nothing of theirs where ours says it)
if ours4 ~= "cr:level=5,ccr:type=Beast" then problem("creature 4's Creature, its type and class unnamed: %s", ours4) end
do
	local _, acts4 = rowsOf("npc:4", "Actions")
	if acts4 ~= "target=" then problem("creature 4's Actions: %s", acts4) end
end
-- type 10 ("Not specified") is no row; theirs only where our row shows nothing
local _, ours6 = rowsOf("npc:6", "Creature")
if ours6 ~= "cr:level=5" then problem("creature 6's Creature, of type 10: %s", ours6) end
local _, theirs3 = rowsOf("npc:3", "Creature")
if theirs3:find("ccr:type", 1, true) then problem("creature 3's type named by us, theirs shown too: %s", theirs3) end
local _, theirs4 = rowsOf("npc:4", "Creature")
if not theirs4:find("ccr:type=Beast", 1, true) then problem("creature 4's type unnamed by the game, theirs not shown: %s", theirs4) end
local _, wolf = rowsOf("npc:901", "Creature")
if not wolf:find("ccr:level=10-12,ccr:class=elite,ccr:type=Beast", 1, true) then problem("the claimed wolf's Creature: %s", wolf) end
local _, vend = rowsOf("npc:900", "Creature")
if not vend:find("ccr:side=Horde", 1, true) then problem("the claimed vendor's Creature: %s", vend) end
local _, side7 = rowsOf("quest:777", "Quest")
if not side7:find("cq:side=Horde", 1, true) then problem("quest 777's side: %s", side7) end
-- Home's Profession trainers, a level: each profession some profession trainer teaches (ours: its
-- lessons' spells' line; theirs: the pack's line of their lessons' need, named by the game), a door to
-- its trainers; a class trainer's Cooking lesson none; a trainer of no known kind not checked yet
local level = {}
for _, it in ipairs(C.BookListModel.professionLevel({ place = C.BookPlaces.list("pick", "profession") })) do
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
for _, it in ipairs(WowCompanionCompendium.BookList.items()) do if it.key then fishers[#fishers + 1] = it.key end end
if not (table.concat(fishers, ","):find("npc:9", 1, true) and table.concat(fishers, ","):find("npc:15", 1, true)) then
	problem("Fishing trainers: %s", table.concat(fishers, ","))
end
if said:find("npc:15=", 1, true) then problem("a trainer whose lesson is Fishing's spell is not checked yet: %s", said) end
while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
-- Find: "<Profession> trainer"
local FXp = C.BookIndex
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
local _, gave1 = rowsOf("quest:1", "Rewards")
if gave1:find("108", 1, true) or gave1:find("reward:coin", 1, true) then problem("quest 1's Gives mixed in another character's: %s", gave1) end
B.Add(book, { kind = "handin", src = "npc", id = 2, quest = 9, coin = 50, xp = 300 }, NOW + 50, "c2")
local nine = section("questknown:9", "Records")
assert(nine.rows[1].name=="Other character's offer" and nine.rows[1].right:find("300 XP",1,true))
local _, theirs = rowsOf("quest:777", "Quest")
for _, want in ipairs({ "cq:zone=Durotar", "cq:race=yours" }) do
	if not theirs:find(want, 1, true) then problem("quest 777's Quest lacks %s: %s", want, theirs) end
end
local _, theirs8 = rowsOf("quest:778", "Quest")
if not theirs8:find("cq:race=not yours", 1, true) then problem("quest 778, for Skyborne alone: %s", theirs8) end
local sky = C.Claims.Quest(778).races
if C.Claims.ForRace(sky, 95) ~= true or C.Claims.ForRace(sky, 2) ~= false or C.Claims.ForRace("*", 33) ~= true then
	problem("Claims.ForRace misreads a quest's races")
end
-- the zone's list holds the quests whose log zone others put in it, by level, each a door to its page,
-- one of an area within the zone saying it; a list of hundreds asks the game only for the rows painted
QUEST_ASKS = 0
local zq = {}
for i, r in ipairs(C.BookZoneModel.zoneQuestRows(MAP)) do if i <= 2 then zq[#zq + 1] = r.key .. "=" .. r.right end end
if table.concat(zq, ",") ~= "quest:1000=,quest:1003=" then problem("the zone's quests by level: %s", table.concat(zq, ",")) end
local named = {}
for _, r in ipairs(C.BookZoneModel.zoneQuestRows(MAP)) do if r.quest == 777 or r.quest == 778 then named[#named + 1] = r.key .. "=" .. r.right end end
if table.concat(named, ",") ~= "quest:777=level 12,quest:778=level 13  Durotar  Alliance" then problem("the zone's quests logged here: %s", table.concat(named, ",")) end
UI.push(C.BookPlaces.list("zone", MAP, "Test Zone"))
frames(2)
local headed = false
for _, it in ipairs(WowCompanionCompendium.BookList.items()) do if it.key == "head:zq" then headed = true end end
if not headed then problem("the zone's list has no Quests logged here heading") end
UI.push(C.BookPlaces.list("zonequests", MAP, "Test Zone: quests"))
frames(2)
if QUEST_ASKS > 60 then problem("a zone's %d quests asked the game for %d titles at once", #C.BookZoneModel.zoneQuestRows(MAP), QUEST_ASKS) end
while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
local clam = C.BookStore.catalogue.objects[903]
if not (clam and clam.unseen) then problem("the claimed clam 903: %s", tostring(clam and clam.unseen)) end
local _, opened = rowsOf("getopen:159", "Comes from (EG Link)")
if not (opened:find("ci:object:903", 1, true) and opened:find("ci:object:904", 1, true)) then problem("item 159's Comes from (EG Link): %s", opened) end
-- each thing's How we know holds every way its windows gave (a creature's group corpses, an object's),
-- each record's apart, as the item's page names them; a container's on its page
for _, want in ipairs({ { "npcknown:901", "Drops (EG Link)", "item:159=2 of 5" }, { "npcknown:901", "Drops, in groups (EG Link)", "item:159=1 of 3" },
	{ "objectknown:903", "Gave (EG Link)", "item:159=1 of 7" }, { "item:2589", "Contains", "item:159=4 of 4" } }) do
	local _, words = rowsOf(want[1], want[2])
	if not words:find(want[3], 1, true) then problem("%s's %s: %s", want[1], want[2], words) end
end
-- the quests that ask for an item (EG Link's quest 777 asks for 2 of item 159): its page names them, apart
-- from Get it (an objective is never a reward)
do
	local _, asked = rowsOf("item:159", "Quests that ask for it")
	if not asked:find("askedby:777=2 needed", 1, true) then problem("item 159's Quests that ask for it: %s", asked) end
end
-- the item's page through the window: the cursor down every row (the preview drawn for each), each
-- row pressed and its place walked the same way, then circle back: nothing throws, no list is empty
local page = BOOKPAGE
local function walk(where, depth)
	local ok, err = pcall(frames, 1)
	if not ok then problem("%s: %s", where, tostring(err)) return end
	local n = #WowCompanionCompendium.BookList.stops()
	if n == 0 then
		local seen = {}
		for _, slot in ipairs(WowCompanionCompendium.BookList.slots()) do
			WowCompanionCompendium.BookList.setScroll(slot.top)
			for _, b in ipairs(WowCompanionCompendium.BookList.pool()) do
				if b:IsVisible() and not b.stop and b.entry and (b.name:GetText() or "") ~= "" then seen[b.entry] = true end
			end
			if WowCompanionCompendium.BookList.items()[slot.item].heading or WowCompanionCompendium.BookList.items()[slot.item].note then
				for _, h in ipairs(WowCompanionCompendium.BookList.heads()) do
					if h:IsVisible() and h.oy == -(slot.top - WowCompanionCompendium.BookList.scroll()) and (h.text:GetText() or "") ~= "" then seen[WowCompanionCompendium.BookList.items()[slot.item]] = true end
				end
			end
		end
		if #WowCompanionCompendium.BookList.items() == 0 then problem("%s: empty page", where) end
		for _, it in ipairs(WowCompanionCompendium.BookList.items()) do if not seen[it] then problem("%s: unreadable %s", where, tostring(it.key)) end end
		return
	end
	for i = 1, n do
		ok, err = pcall(WowCompanionCompendium.BookList.choose, i)
		if ok then ok, err = pcall(frames, 1) end
		if not ok then problem("%s, row %d (%s): %s", where, i, tostring(WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[i]].key), tostring(err)) end
	end
	if depth > 1 then return end
	for i = 1, n do
		local it = WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[i]]
		if it.dest then
			local top = WowCompanionCompendium.BookNav:Top().place.id
			ok, err = pcall(function() WowCompanionCompendium.BookList.choose(i) page.pad.crossDown() end)
			if not ok then problem("%s, row %d (%s) pressed: %s", where, i, tostring(it.key), tostring(err))
			elseif WowCompanionCompendium.BookNav:Top().place.id ~= top then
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
	while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
end
-- an item's page: what it is first: the item as the block's own head (its name, its picture, and
-- under the name its level, its slot and its kind: the tooltip's line that says exactly those is the
-- head's), then every other line of its tooltip in the tooltip's order, all of them in one block
-- that is no stop (never a row a line, never behind an "All n" door), what a vendor pays its last
-- line and labelled so, never "Vendor"; the tooltip's blank line and its own price line are no
-- lines of the block
local itemSec = SECTIONS_MADE("item:159")[1]
local block = itemSec and itemSec.rows[1]
if not (itemSec and itemSec.label == "Item" and #itemSec.rows == 1 and block.tip and block.note) then
	problem("item 159's own section is not one block of its tooltip: %d rows", itemSec and #itemSec.rows or -1)
else
	local said = {}
	for _, l in ipairs(block.tip) do said[#said + 1] = l.left:sub(1, 22) .. (l.right and ("=" .. l.right) or "") end
	local want = "Claimed Cloth|Binds when equipped|+5 Agility|Requires Level 20|3 - 7 Damage=Speed 2.60|"
		.. "Use: Restores 1000 hea|Equip: Improves your c|(3) Set: Increases dam|\"A cloth claimed from |Vendors for=3129c"
	if table.concat(said, "|") ~= want then problem("item 159's tooltip block: %s, want %s", table.concat(said, "|"), want) end
	if block.tip.kind ~= "Item Level 25   Head   Leather" or block.tip.icon ~= 1 then
		problem("item 159's head: %s, picture %s", tostring(block.tip.kind), tostring(block.tip.icon))
	end
end
UI.push(C.BookPlaces.thing("item:159"))
local stops, doors = 0, 0
for _, it in ipairs(WowCompanionCompendium.BookList.items()) do
	if it.tip and not (it.note and WowCompanionCompendium.BookList.tipHigh(it, 300) > #it.tip * WC.Style.TIP_LINE) then problem("item 159's block is a stop or has no height for its lines") end
	if (it.key or ""):find("^it:") and not it.note then stops = stops + 1 end
	if (it.key or "") == "all:Item" then doors = doors + 1 end
end
if stops > 0 or doors > 0 then problem("item 159's page: %d stops of the item's own lines, %d doors to the rest of them", stops, doors) end
while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
-- an item with a price history (101): every row under Price goes somewhere (its usual price and
-- how fast it leaves are facts under the chart, never stops that open nothing); units seen gone is the
-- day's four counts as one block that is no stop, the counts adding up to the observed units
do
	local when, idle = nil, {}
	for _, sec in ipairs(SECTIONS_MADE("item:101")) do
		for _, r in ipairs(sec.rows) do
			if (r.key or ""):find("^price:") and not r.dest then idle[#idle + 1] = r.key end
		end
		if sec.label == "Units seen gone" then when = sec end
	end
	if #idle > 0 then problem("item 101's Price rows that go nowhere: %s", table.concat(idle, ", ")) end
	if when then
		local block, sum = when.rows[1], 0
		for _, n in ipairs(block and block.bars or {}) do sum = sum + n end
		if not (#when.rows == 1 and block.note and block.bars and #block.bars == 4 and sum == 30 and when.right == "By time of scan") then
			problem("item 101's units seen gone: %d rows, bars adding to %d under '%s'", #when.rows, sum, when.right)
		end
	else
		problem("item 101 has no Units seen gone section")
	end
end
for _, sec in ipairs(SECTIONS_MADE("item:159")) do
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
local _, soldTerse = rowsOf("getsell:159", "Sold by (EG Link)")
if not soldTerse:find("npc:900=25c to 30c for 5", 1, true) then problem("item 159's Sold by (EG Link), its price at the standing: %s", soldTerse) end
-- each seller's read its own row, how many players' (item 99999, sold by two reads of two builds: each
-- seller's read its own row, never the first's as the item's)
local _, src99999 = rowsOf("known:99999", "Source")
local vname = C.NpcNamed(900) and C.NpcName(900) or "Claimed Vendor"
if not (src99999:find("ci:read:900=3+ players", 1, true) and src99999:find("ci:read:8=4+ players", 1, true)) then
	problem("item 99999's Source: %s", src99999)
end
-- no build numbers or file counts anywhere a player reads, a source named plainly and short (R16 brd-1:
-- a quest page's also-done line said "2 characters, 2 members, build 1.60.1.71139"): every word of the
-- pages of what other players' records name, and of their How we know
do
	local function talk(words)
		local w = tostring(words or ""):lower()
		return w:find("%d+%.%d+%.%d+") or w:find("%f[%a]build%f[%A]") or w:find("%f[%a]files?%f[%A]") or w:find("%f[%a]members%f[%A]")
	end
	for _, key in ipairs({ "item:159", "item:99999", "known:159", "known:99999", "npc:900", "npcknown:900", "npc:8", "npcknown:8",
		"quest:777", "questknown:777", "quest:778" }) do
		for _, sec in ipairs(SECTIONS_MADE(key)) do
			if talk(sec.label) or talk(sec.right) then problem("%s's section %q says %q", key, tostring(sec.label), tostring(sec.right)) end
			for _, r in ipairs(sec.rows) do
				for _, words in ipairs({ r.name or "", r.right or "", r.note or "", r.cols and table.concat(r.cols, " ") or "" }) do
					if talk(words) then problem("%s's %s says %q", key, sec.label, words) end
				end
			end
		end
	end
	local also = section("quest:777", "These characters had also done")
	if not (also and also.rows[1].note == "EG Link, 2+ players") then
		problem("quest 777's also done names its source %q", tostring(also and also.rows[1].note))
	end
	local origFacts = C.BookRecipeModel.itemFacts
	C.BookRecipeModel.itemFacts = function() return { loaded = true, lines = { "Recorded in loot (EG Link Forever 1.60.1.71139 dataset) 2026-12-01" } } end
	local fact
	for _, r in ipairs(C.BookItemModel.howSections(159)[1].rows) do if r.key == "how:1" then fact = r.note end end
	C.BookRecipeModel.itemFacts = origFacts
	if not fact or talk(fact) then problem("an item's evidence says %q", tostring(fact)) end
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
	UI.page.host.head.w, UI.chipBar.w, UI.body.w, UI.body.h, UI.shift.w, UI.shift.h = w, w, w, h - 48, w, h - 48
	UI.lay()
	frames(1)
end
-- a row of values in columns: each column as wide as its widest value and never cut, every value drawn
-- (beside the name, on a line under it, or Where under it, wrapped); the name's room never less than
-- its longest word (unless one word is wider than the whole row), wrapped when it must; the row as high
-- as its lines
local function checkCols(b, s, where)
	local it = b.entry
	local room = WowCompanionCompendium.BookList.contentFrame():GetWidth() - 40 - 28
	local floor = 0
	for word in tostring(it.name or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gmatch("%S+") do floor = math.max(floor, wide(word)) end
	local colsW, below, drawn = 0, false, {}
	for j, w in ipairs(s.group.w) do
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
	if nameW + 1 > nameRoom and (b.name.wraps == false or (b.name.maxLines or 0) > 0) then problem("%s: row %s's name cut", where, tostring(it.key)) end
	if under ~= "" and (b.right.wraps == false or (b.right.maxLines or 0) > 0 or (b.right.w or 0) > 0) then problem("%s: row %s's Where cut", where, tostring(it.key)) end
	local underRoom = below and room or nameRoom
	local lines = math.ceil(math.max(nameW, 1) / math.max(1, nameRoom)) + (below and 1 or 0) + (under ~= "" and math.ceil(wide(under) / math.max(1, underRoom)) or 0)
	if not s or s.h < lines * 12 then problem("%s: row %s %s high for %d lines", where, tostring(it.key), tostring(s and s.h), lines) end
end
for _, size in ipairs({ { 740, 400 }, { 530, 254 }, { 950, 600 } }) do
	sized(size[1], size[2])
	for _, key in ipairs({ "item:159", "item:99999", "npc:900", "npc:901", "npcknown:901" }) do
		while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
		UI.push(C.BookPlaces.thing(key))
		frames(2)
		local where = ("%s at %dx%d"):format(key, size[1], size[2])
		-- every row of the page, scrolled through
		local seen, checked, colRows = {}, 0, 0
		for _ = 1, 200 do
			for _, b in ipairs(WowCompanionCompendium.BookList.pool()) do
				local it = b.entry
				if b:IsShown() and it and not it.tile and it.kind~="field" and not seen[it] then
					seen[it] = true
					checked = checked + 1
					local s
					for _, slot in ipairs(WowCompanionCompendium.BookList.slots()) do if WowCompanionCompendium.BookList.items()[slot.item] == it then s = slot break end end
					local room = WowCompanionCompendium.BookList.contentFrame():GetWidth() - WowCompanionCompendium.BookList.rowLead(it) - WowCompanionCompendium.BookList.rowTail(it)
					local nameW, rightW = wide(b.name.text), wide(b.right.text)
					if (b.name.text or "") == "" then problem("%s: row %s has no name: %s", where, tostring(it.key), tostring(b.right.text)) end
					-- the long tooltip lines (Use:, Equip:, a set's, the flavour) wrap at every size
					if it.key and it.key:find("^it:tip:%d+$") and tonumber(it.key:match("%d+")) >= 8 and b.form ~= "two" then
						problem("%s: the long tooltip line %s laid on one line", where, it.key)
					end
					if b.form == "cols" then
						colRows = colRows + 1
						checkCols(b, s, where)
					elseif b.form == "two" or b.form == "factTwo" or b.form == "factKVTwo" then
						local lines = math.ceil(nameW / room) + math.ceil(rightW / room)
						if b.name.wraps == false or b.right.wraps == false or (b.name.maxLines or 0) > 0 or (b.right.maxLines or 0) > 0 or (b.name.w or 0) > 0 or (b.right.w or 0) > 0 then
							problem("%s: two-line row %s cut to a width or a line count", where, tostring(it.key))
						end
						if not s or s.h < lines * 12 then problem("%s: two-line row %s %s high for %d lines", where, tostring(it.key), tostring(s and s.h), lines) end
					elseif nameW + (rightW > 0 and rightW + 8 or 0) + 1 > room then -- a pixel to spare
						problem("%s: row %s cut, its name (%d) and the words at its right (%d) past its room %d: %s | %s", where, tostring(it.key),
							nameW, rightW, room, tostring(b.name.text), tostring(b.right.text))
					end
				end
			end
			if WowCompanionCompendium.BookList.scroll() >= WowCompanionCompendium.BookList.most() then break end
			WowCompanionCompendium.BookList.setScroll(WowCompanionCompendium.BookList.scroll() + WowCompanionCompendium.BookList.viewH())
		end
		if checked == 0 then problem("%s painted no rows", where) end
		if key == "npcknown:901" and colRows == 0 then problem("%s painted no row of values in columns", where) end
	end
end
-- a long creature name and a long zone at the smallest size: Where goes under the name, or the
-- columns on a line of their own, never a name squeezed past its longest word
sized(530, 254)
do
	WowCompanionCompendium.BookList.layRows({ { heading = "Dropped by (EG Link)", key = "head:long", cols = { "Looted", "A kill", "Each", "Where" } },
		{ key = "long:1", name = "Thunderhead Hippogryph", cols = { "12 of 120", "33%", "2.5", "The Southern Barrens of the Farthest East" } },
		{ key = "long:2", name = "Supercalifragilisticexpialidocious Brute", cols = { "1 of 2", "50%", "", "Durotar" } } })
	local n = 0
	for _, b in ipairs(WowCompanionCompendium.BookList.pool()) do
		if b:IsShown() and b.entry and b.entry.cols then
			n = n + 1
			local slot
			for _, s in ipairs(WowCompanionCompendium.BookList.slots()) do if WowCompanionCompendium.BookList.items()[s.item] == b.entry then slot = s break end end
			checkCols(b, slot, "a long name and zone at 530x254")
		end
	end
	if n ~= 2 then problem("a long name and zone at 530x254: %d rows of values drawn", n) end
	WowCompanionCompendium.BookRedraw()
end
sized(740, 400)
-- a list longer than the size memo's generation (7,500 rows, each its own words) laid twice: the
-- second lay measures nothing (the memo turns between lays, never within one)
local gauge, measured = WowCompanionCompendium.BookList.gauge, 0
WowCompanionCompendium.BookList.gauge = function(...) measured = measured + 1 return gauge(...) end
local long = {}
for i = 1, 7500 do long[i] = { key = "long:" .. i, name = "Row " .. i, right = i .. " yd" } end
WowCompanionCompendium.BookList.layRows(long)
local first = measured
measured = 0
WowCompanionCompendium.BookList.layRows(long)
if first == 0 or measured > 0 then problem("a 7,500-row list laid twice measured %d then %d", first, measured) end
WowCompanionCompendium.BookList.gauge = gauge
WowCompanionCompendium.BookRedraw()
while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
UI.push(C.BookPlaces.thing("item:159"))
frames(2)
SECTIONS_MADE("item:159")
frames(300) -- (its ways made again for the draws that asked: each a slice at a time)
-- its name, the page's title, in its quality's colour
WowCompanionCompendium.BookRedraw()
local title
for _, b in ipairs(UI.header.trail.buttons) do if b:IsShown() then title = b.text.text end end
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
	WowCompanionCompendium.BookRedraw()
	frames(1)
	if asks ~= 1 then problem("a draw of item 159's page asked the game what it is %d times", asks) end
	-- Resolve any earlier shared index request before simulating a cache miss.
	for _, f in ipairs(FRAMES) do
		if f.events and f.events.ITEM_DATA_LOAD_RESULT then f.scripts.OnEvent(f, "ITEM_DATA_LOAD_RESULT", 159, true) end
	end
	frames(30)
	asks, UNSENT = 0, true
	WowCompanionCompendium.BookRedraw()
	frames(1)
	if not (asks == 1 and loads == 1) then problem("a draw of an item the game has not sent: asked what it is %d times, asked for it %d times", asks, loads) end
	-- (its ways made again for that draw, a slice at a time, and the page drawn with them)
	frames(300)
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
	-- Reopening during the shared cooldown must not send another request.
	WowCompanionCompendium.BookRedraw()
	frames(1)
	UI.pop()
	UI.push(C.BookPlaces.thing("item:159"))
	frames(2)
	if loads ~= 0 then problem("an item the game cannot send was asked for %d times more as its page was drawn and opened again", loads) end
	-- Failed answers must not create a request loop in the index either.
	do
		local FX = C.BookIndex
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
	CLOCK = CLOCK + 11000
	WowCompanionCompendium.BookRedraw()
	frames(1)
	if loads ~= 1 then problem("item retry after cooldown made %d requests", loads) end
	asks, loads = 0, 0
	UNSENT = nil
	answer(true)
	-- One read by ItemNames validates the arriving data, one paints its page.
	if asks ~= 2 then problem("expected validation and repaint after item arrival, got %d reads", asks) end
	UNSENT = nil
	C_Item.GetItemInfo, C_Item.RequestLoadItemDataByID = info, load
	WowCompanionCompendium.BookRedraw()
	frames(1)
end
-- The selected recipe survives an input change. Selecting its seller frames that seller.
do
	-- its first recipe (Used in, below Get it), chosen as the pad would
	for i, at in ipairs(WowCompanionCompendium.BookList.stops()) do
		local x = WowCompanionCompendium.BookList.items()[at]
		if x and x.dest and x.dest.place.key == "recipe:6499" then WowCompanionCompendium.BookList.choose(i) break end
	end
	local cur = WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[WowCompanionCompendium.BookList.selected()] or 0]
	if not (cur and cur.dest and cur.dest.place.key == "recipe:6499" and not WowCompanionCompendium.BookMap.frame():IsShown() and WowCompanionCompendium.BookPreview.peekSpell() == 6499 and WowCompanionCompendium.BookPreview.peekLines()[1]:GetText() == cur.name) then
		problem("item 159: the first recipe has no recipe preview")
	end
	MOUSE = true
	WowCompanionCompendium.BookRedraw()
	assert(WowCompanionCompendium.BookPreview.peekSpell() == 6499, "changing input lost the selected recipe")
	for i, index in ipairs(WowCompanionCompendium.BookList.stops()) do
		local row = WowCompanionCompendium.BookList.items()[index]
		if row.e and row.e.npc == 900 then WowCompanionCompendium.BookList.choose(i); break end
	end
	local sub = WowCompanionCompendium.BookMap.E.sub
	if not (WowCompanionCompendium.BookMap.frame():IsVisible() and sub and sub.e and sub.e.npc == 900 and sub.map == MAP and sub.placed and #sub.placed.spots > 0) then
		problem("item 159: its map preview did not frame the planted seller")
	end
	MOUSE = false
	WowCompanionCompendium.BookRedraw()
end
while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
-- A profession's page, a catalog (player/research/profession-catalog-design-2026-12-08.md): the search
-- box first, then Blizzard's groups as plain headings (the first titling the Skill column), rows by the
-- skill they need; Season of Discovery's copies the last run, under All recipes alone; a material's
-- name finds the recipes that use it ("uses X"); words only All recipes answers: one row that switches
-- the chip; circle clears the words. The preview: captions and lines, prices still arriving said so
-- (never "not known"), nothing important cut at the narrowest width (about 190)
do
	local LW = 165
	local lwName = C.Game.SkillLineName(LW) or ("Skill " .. LW)
	local profs = C.BookListModel.of({ place = C.BookPlaces.list("recipes", nil, "Professions") }).items
	local lwRow
	for _, it in ipairs(profs) do if it.key == "line:" .. LW then lwRow = it end end
	if not (lwRow and lwRow.right:find("^%d+ recipes?$") and lwRow.icon) then problem("Professions: Leatherworking's row says %s", tostring(lwRow and lwRow.right)) end
	UI.push(C.BookPlaces.list("recipes", LW, lwName))
	frames(2)
	local ent = WowCompanionCompendium.BookNav:Top()
	local function runs()
		local heads, bad, last = {}, nil, nil
		for _, it in ipairs(WowCompanionCompendium.BookList.items()) do
			if it.heading then heads[#heads + 1] = it.heading last = -1
			elseif it.key and it.key:find("^recipe:") then
				local n = C.BookRecipeModel.recipeSkill(tonumber(it.key:match("%d+"))) or math.huge
				if last and n < last then bad = it.name end
				last = n
				if not (it.icon and it.cols and it.cols[1] and it.right == "") then bad = (bad or "") .. " (row " .. it.name .. ")" end
			end
		end
		return heads, bad
	end
	-- one row layout whatever the words' length (the player's photo, 2026-12-09: a name wrapped beside
	-- "uses Large Glowing Shard" in one run, the words under the name in the next): every recipe row of
	-- every run in one table, its columns beside the name, its words under it in the name's room
	local function oneLayout(why)
		local W, g, room = WowCompanionCompendium.BookList.contentFrame():GetWidth(), nil, nil
		WowCompanionCompendium.BookList.layAll()
		for i, it in ipairs(WowCompanionCompendium.BookList.items()) do
			if it.key and it.key:find("^recipe:") then
				local lay = WowCompanionCompendium.BookList.slots()[i].columns
				g, room = g or WowCompanionCompendium.BookList.slots()[i].group, room or lay.nameRoom
				if WowCompanionCompendium.BookList.slots()[i].group ~= g or lay.numsBelow or lay.nameRoom ~= room or (it.under and lay.under ~= it.under) then
					problem("%s: %s lays out apart from the rows above it (mode %s, name's room %s of %s)", why, it.name,
						tostring(WowCompanionCompendium.BookList.slots()[i].group and WowCompanionCompendium.BookList.slots()[i].group.mode), tostring(lay.nameRoom), tostring(room))
				end
			end
		end
	end
	oneLayout("Made or taught")
	local first, second = WowCompanionCompendium.BookList.items()[1], WowCompanionCompendium.BookList.items()[2]
	if not (first and first.kind=="field" and first.key == "recipes:find" and first.name == "Search " .. lwName) then problem("the catalog's first row is no search box: %s", tostring(first and first.name)) end
	if not (second and second.heading and second.cols and second.cols[1] == "Skill") then problem("the catalog's first run titles no Skill column") end
	local heads, bad = runs()
	if #heads < 2 or bad or table.concat(heads, "|"):find("Season of Discovery", 1, true) then
		problem("Made or taught's runs: %s (out of order: %s)", table.concat(heads, ","), tostring(bad))
	end
	UI.setFilter("catalog")
	frames(1)
	heads, bad = runs()
	if heads[#heads] ~= "Season of Discovery" or bad then problem("All recipes' runs: %s (out of order: %s)", table.concat(heads, ","), tostring(bad)) end
	oneLayout("All recipes")
	local turtle
	for _, it in ipairs(WowCompanionCompendium.BookList.items()) do if it.key == "recipe:10511" then turtle = it end end
	if not (turtle and turtle.cols[1] == "185" and turtle.name == "Turtle Scale Breastplate") then problem("Turtle Scale Breastplate's row: %s", tostring(turtle and turtle.cols[1])) end
	-- a material's name: Wicked Leather Gauntlets found by it, saying so
	local mat = CompendiumProfessions.Recipes[19049][3][1]
	local mname = C.Claims.ItemName(mat) or C.Game.ItemName(mat)
	if not mname then problem("Wicked Leather Gauntlets' first material has no name here")
	else
		ent.find = mname
		WowCompanionCompendium.BookRedraw()
		frames(1)
		local wicked
		for _, it in ipairs(WowCompanionCompendium.BookList.items()) do if it.key == "recipe:19049" then wicked = it end end
		if not (wicked and wicked.under == "uses " .. mname and wicked.cols[1] == C.BookRecipeModel.skillWords(19049)) then
			problem("searching %q: Wicked Leather Gauntlets says %s under %s", mname, tostring(wicked and wicked.under), tostring(wicked and wicked.cols[1]))
		end
		oneLayout("searching " .. mname)
		if not (UI.model.clear and WowCompanionCompendium.BookList.items()[1].asked and WowCompanionCompendium.BookList.items()[1].name == mname) then problem("the catalog's words asked: no clear for circle") end
	end
	-- words only All recipes answers, under Made or taught: one row that switches the chip
	local only
	for _, spell in ipairs(CompendiumProfessions.LineRecipes[LW]) do
		if not C.BookIndex.recipeWitness(spell) then
			local q, other = CompendiumProfessions.Recipes[spell][1]:lower(), false
			for _, s2 in ipairs(CompendiumProfessions.LineRecipes[LW]) do if C.BookIndex.recipeWitness(s2) and C.BookItemModel.recipeMatch(s2, q) then other = true break end end
			if not other then only = CompendiumProfessions.Recipes[spell][1] break end
		end
	end
	UI.setFilter("all")
	ent.find = only or ""
	WowCompanionCompendium.BookRedraw()
	frames(1)
	local more = WowCompanionCompendium.BookList.items()[#WowCompanionCompendium.BookList.items()]
	if not (only and more and more.key == "recipes:more" and more.name:find("^%d+ more in All recipes$") and more.setFilter == "catalog") then
		problem("searching %q under Made or taught: no row to All recipes (%s)", tostring(only), tostring(more and more.name))
	else
		UI.cross.Plain(more)
		frames(1)
		if WowCompanionCompendium.BookNav:Top().filter ~= "catalog" then problem("the row to All recipes did not switch the chip") end
	end
	UI.editor.clear()
	frames(1)
	if (ent.find or "") ~= "" or UI.model.clear then problem("circle did not clear the catalog's words") end
	-- prices still arriving: said so, never "not known"
	local ready = C.Ready
	C.Ready = function() return false end
	local peek = C.BookItemModel.recipePeek(19049)
	local mk = C.BookRecipeModel.makeItSection(19049)
	C.Ready = ready
	local said = {}
	for _, r in ipairs(mk.rows) do said[#said + 1] = r.note or r.right end
	local arriving = peek.total and peek.total.checking
	for _, m in ipairs(peek.materials) do arriving = arriving and (m.cost or m.checking) end
	if not arriving or table.concat(said, "|"):find("not known", 1, true) or not mk.rows[#mk.rows].note:find("Checking merchants", 1, true) then
		problem("prices still arriving read as unknown: %s / %s", tostring(peek.total and peek.total.checking), table.concat(said, "|"))
	end
	-- The preview in columns (the player, 2026-12-09: "loose label-over-value lines"): every word on one
	-- of four left edges (the head's words, the labels, the values, the materials' names), every sum on
	-- one right edge, each material one line in rows of one pitch, whatever its words' length; at the
	-- narrowest the head, Makes, Learn and the materials all there, and no words sending to Open (the
	-- legend's). A hand-made preview with words too long for any column first, then the recipe's own.
	local pw, ph = WowCompanionCompendium.BookPreview.frame():GetWidth(), WowCompanionCompendium.BookPreview.frame():GetHeight()
	local long = "Thoroughly Overlong Elementium Reinforced Sharpening Compound of the Ages"
	local made = { icon = 1, name = "Dense Sharpening Stone", sub = "Weapon Stones · skill 225",
		facts = { { label = "Makes", text = "Weapon stone, twenty to a stack, bound to whoever picks it up first" }, { text = "Other · level 35", quiet = true },
			{ label = "Learn", text = "Brikk Keencraft, Stranglethorn Vale", cost = WC.Style.Money(9000) }, { text = "and 2 more trainers", quiet = true } },
		materials = { { icon = 1, name = long, count = 12, cost = 4800 }, { icon = 1, name = "Dense Stone", count = 1, cost = 780 },
			{ icon = 1, name = "Coal", count = 2, checking = true } },
		total = { copper = 5580, missing = 2 } }
	local function laid(peek, why)
		WowCompanionCompendium.BookPreview.drawPeek(peek, -4)
		local lefts, rights, texts, at = {}, {}, {}, {}
		for _, f in ipairs(WowCompanionCompendium.BookPreview.peekLines()) do
			if f.shown ~= false and f:IsShown() then
				texts[#texts + 1] = f:GetText()
				at[f:GetText()] = at[f:GetText()] or {}
				table.insert(at[f:GetText()], f)
				local p = f.pts or {}
				if p.TOPRIGHT then rights[p.TOPRIGHT[1]] = true elseif p.TOPLEFT then lefts[p.TOPLEFT[1]] = true end
			end
		end
		local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
		if count(lefts) > 4 or count(rights) > 2 then problem("%s: words on %d left edges and %d right ones (the counts' and the sums')", why, count(lefts), count(rights)) end
		local pitch, last
		for _, m in ipairs(peek.materials) do
			local f = at[m.name] and table.remove(at[m.name], 1)
			if f then
				if not (f.wraps == false and f.maxLines == 1) then problem("%s: the material %q may wrap", why, m.name) end
				local y = f.pts.TOPLEFT[2]
				if last and pitch and math.abs((last - y) - pitch) > 0.01 then problem("%s: the materials' rows are not one pitch (%s at %s, %s under the last)", why, m.name, tostring(y), tostring(pitch)) end
				if last then pitch = last - y end
				last = y
			end
		end
		return table.concat(texts, "|")
	end
	for _, size in ipairs({ { 198, 320 }, { pw, ph } }) do
		WowCompanionCompendium.BookPreview.frame():SetSize(size[1], size[2])
		laid(made, ("a long preview at %d"):format(size[1]))
		local all = laid(C.BookItemModel.recipePeek(19049), ("Wicked Leather Gauntlets at %d"):format(size[1]))
		for _, want in ipairs({ "Wicked Leather Gauntlets", "Makes", "Learn", "MATERIALS", C.BookItemModel.recipePeek(19049).materials[1].name }) do
			if not all:find(want, 1, true) then problem("the preview at %d cut %q: %s", size[1], want, all) end
		end
		if all:find("Open", 1, true) then problem("the preview sends to Open in words: %s", all) end
	end
	WowCompanionCompendium.BookPreview.frame():SetSize(pw, ph)
	-- Each column's content stands Style.PANEL_PAD in from every edge of its well, at the window's
	-- border as at the divider, at its top as at its foot (the player, 2026-12-10: Home's list stood
	-- further from its right edge than its left)
	local function pt(f, point) for _, q in ipairs(f.pts and { f.pts[point] } or {}) do return q[1], q[2] end end
	local P = WC.Style.PANEL_PAD
	UI.lay()
	local LW = pt(UI.dark, "BOTTOMRIGHT")
	local sl, st = pt(WowCompanionCompendium.BookList.scrollFrame(), "TOPLEFT")
	local sr, sb = pt(WowCompanionCompendium.BookList.scrollFrame(), "BOTTOMRIGHT")
	if sl ~= P or st ~= -P or LW - sr ~= P or sb ~= P or WowCompanionCompendium.BookList.contentFrame():GetWidth() ~= LW - 2 * P then
		problem("the list's content in from its well's sides %s and %s, its top and foot %s and %s", sl, LW - sr, -st, sb)
	end
	local pl, ptop = pt(WowCompanionCompendium.BookPreview.frame(), "TOPLEFT")
	local pr, pb = pt(WowCompanionCompendium.BookPreview.frame(), "BOTTOMRIGHT")
	if pl - (LW + WC.Style.SEAM) ~= P or pr ~= -P or pb ~= P or ptop > -P then
		problem("the preview in from its well's sides %s and %s, its top and foot %s and %s", pl - (LW + WC.Style.SEAM), -pr, -ptop, pb)
	end
	while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
end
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
	while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
	UI.push(P.list("zone", map or MAP, "Zone"))
	frames(3)
	local said = {}
	for _, it in ipairs(WowCompanionCompendium.BookList.items()) do
		if it.heading then said[#said + 1] = "#" .. it.heading
		elseif it.key and it.key:find("^map:") then
			it = C.BookListModel.resolve(it)
			said[#said + 1] = it.key .. "=" .. it.name .. "|" .. table.concat(it.cols or {}, "|") .. (it.placed and "|placed" or "") .. (it.dest and "|go" or "")
		end
	end
	while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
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
C.BookZoneModel.entranceMemo = {}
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
	for _, d in ipairs(C.BookZoneModel.entrancesOn(map)) do out[#out + 1] = ("%d@%d,%d"):format(d.id, math.floor(d.x + 0.5), math.floor(d.y + 0.5)) end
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
C.BookZoneModel.entranceMemo = {}
-- messages while targeting an object, a boss's encounters, what crafting
-- made and the recipes crafted for it (where, the ranks, the colour last), the variants looted, a
-- lesson already learned by the character who read the list, each read's own build and players
do
-- Replay the Desert Recipe failure and a legacy number equal to a real local ID.
Harvest.ErrorText = function(id) return ({ "Out of range", "You are moving" })[id] end
C.Records.Read("0 session schema=30 time=100\n1 balk o903 ERR_USE_LOCKED_WITH_SPELL_S 1 1451 300 300\n2 balk o903 ERR_SPELL_FAILED_S - 1451 300 300", function(rec, t)
	if rec.kind == "balk" then B.Add(book, rec, t, "c1") end
end)
for _, id in ipairs({ 1, 2, 1 }) do
	HARVEST_ON({ kind = "balk", src = "object", id = 903, error = "ERR_SPELL_FAILED_S", messageID = id, map = MAP, x = 300, y = 300 })
end
if section("object:903", "Errors here") or section("object:903", "Errors while targeted") then problem("object blamed for a UI error") end
local errs = {}
for _, r in ipairs((section("objectknown:903", "Errors while targeted") or { rows = {} }).rows) do errs[#errs + 1] = r.note end
if table.concat(errs, ",") ~= "Out of range ×2,You are moving,Spell failed (reason not recorded),Locked (requirement not recorded) · Recorded number: 1" then problem("the object's errors: %s", table.concat(errs, ",")) end
HARVEST_ON({ kind = "encounter", id = 1084, difficulty = 1, size = 5, won = true, creatures = { 901 } })
HARVEST_ON({ kind = "encounter", id = 1084, difficulty = 99, size = 5, won = false, creatures = { 901 } })
local _, fought = rowsOf("npc:901", "Onyxia")
if fought ~= "enc:fought=2,enc:won=1,enc:difficulty=Normal,enc:size=5" then problem("the boss's encounters: %s", fought) end
-- a recipe the client's tables say makes item 159, its pack entries put back after
local pack = CompendiumProfessions
local making159, recipe3001 = pack.RecipesMaking[159], pack.Recipes[3001]
pack.RecipesMaking[159], pack.Recipes[3001] = { 3001 }, { "Weave Claimed Cloth", { 159, 1 }, {} }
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
-- both characters crafted on MAP: one place, every character's points in it
local where = section("item:159", "Where crafted")
local points = 0
for _, spot in ipairs(where and #where.rows == 1 and where.rows[1].placed and where.rows[1].placed.spots or {}) do points = points + spot.support end
if points ~= 3 then problem("item 159's Where crafted: %d rows, %d points (want one row, 3 points)", where and #where.rows or 0, points) end
pack.RecipesMaking[159], pack.Recipes[3001] = making159, recipe3001
-- one Used in, each recipe saying how many it takes (Boiled Clams: one water)
local usedIn = 0
for _, sec in ipairs(SECTIONS_MADE("item:159")) do if sec.label == "Used in" then usedIn = usedIn + 1 end end
local _, usedWords = rowsOf("item:159", "Used in")
if usedIn ~= 1 or not usedWords:find("recipe:6499=x1", 1, true) then problem("item 159's Used in (%d sections): %s", usedIn, usedWords) end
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
while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
UI.push(P.list("zone", MAP, "Zone"))
frames(2)
local fished = {}
for _, it in ipairs(WowCompanionCompendium.BookList.items()) do
	if it.key == "head:fisharea" then fished[#fished + 1] = "#" .. it.heading .. "|" .. table.concat(it.cols or {}, "|")
	elseif it.key and it.key:find("^fisharea:") then fished[#fished + 1] = it.key .. "=" .. it.name .. "|" .. table.concat(it.cols or {}, "|") end
end
while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
if table.concat(fished, ",") ~= "#Fished at|Catches,fisharea:99=An area the game has not named|1,fisharea:14=Durotar|3" then
	problem("the zone's catches by area: %s", table.concat(fished, ","))
end
end
-- a flight master: where they flew from its node, the master at the other end named
local flies, flown = rowsOf("npc:900", "Flies to")
if not (flies and #flies.rows == 1 and flown:find("cflight:6", 1, true) and flown:find("1:35", 1, true)) then problem("the claimed vendor's Flies to: %s", flown) end
-- a seen thing: where other players saw it, hints beside its own places
if #C.BookStore.othersAt(s8, MAP) ~= 1 then problem("the seen vendor's others' places: %d, want 1", #C.BookStore.othersAt(s8, MAP)) end
-- Drop Tables' counts: their own sections beside EG Link's, the beta's share said, never summed
-- Keep observed windows, quantities and corpse coverage separate.
local function sec(key, label) local s = section(key, label) return s and table.concat(s.cols or {}, "|") or "none" end
local _, theirDrops = rowsOf("npcknown:901", "Drops (EG Link)")
for _, want in ipairs({ "ckills:npc:901=9 of 11", "cunknown:npc:901=1", "item:159=2 of 5|3" }) do
	if not theirDrops:find(want, 1, true) then problem("the wolf's Drops (others) lack %s: %s", want, theirDrops) end
end
if sec("npcknown:901", "Drops (EG Link)") ~= "Looted|Each" then problem("the wolf's Drops (others) columns: %s", sec("npcknown:901", "Drops (EG Link)")) end
local _, groupDrops = rowsOf("npcknown:901", "Drops, in groups (EG Link)")
for _, want in ipairs({ "ckills:npc:901|group=3", "item:159=1 of 3" }) do
	if groupDrops:find("%%") or not groupDrops:find(want, 1, true) then problem("the wolf's Drops, in groups (others) lack %s: %s", want, groupDrops) end
end
local _, onQuest = rowsOf("npcknown:901", "Drops, on its quest (EG Link)")
if onQuest:find("item:159", 1, true) or not onQuest:find("item:2934=5 of 20", 1, true) then
	problem("the wolf's Drops, on its quest (others): its quest item by the key's mixed counts, or its other drop missing: %s", onQuest)
end
local forQuest
for _, s in ipairs(SECTIONS_MADE("npcknown:901")) do
	if s.label:find("^Drops, on its quest, for ") then
		for _, r in ipairs(s.rows) do if r.key == "item:159" then forQuest = table.concat(r.cols, "|") end end
	end
end
if forQuest ~= "3 of 4" then problem("the wolf's quest item by its quest's own counts: %s", tostring(forQuest)) end
local _, byWords2 = rowsOf("getdrop:159", "Dropped by (EG Link)")
if not byWords2:find("ci:npc:901=2 of 5|3|", 1, true) then problem("item 159's Dropped by (EG Link): %s", byWords2) end
local qBy
for _, s in ipairs(SECTIONS_MADE("getdrop:159")) do
	if s.label:find("^Dropped by, on its quest, for ") then qBy = select(2, rowsOf("getdrop:159", s.label)) end
end
if not (qBy and qBy:find("ci:npc:901|quest|q777=3 of 4", 1, true)) then problem("item 159's Dropped by its quest: %s", tostring(qBy)) end
local _, fromWords = rowsOf("getopen:159", "Comes from (EG Link)")
if fromWords:find("%%") or not fromWords:find("ci:object:904=3 of 3|2|", 1, true) then
	problem("item 159's Comes from (EG Link), no kills there, a shared slot's units uncounted: %s", fromWords)
end
-- Drop Tables' solo kills throughout (with loot, coin, looted, a kill), its groups' apart with no share
local _, dtDrops = rowsOf("npcknown:901", "Drops (Drop Tables)")
for _, want in ipairs({ "cdt:kills=6 of 7", "cdt:coin=7c", "cdt:withcoin=5 of 6", "item:159=2 of 6|2" }) do
	if not dtDrops:find(want, 1, true) then problem("the wolf's Drops (Drop Tables) lack %s: %s", want, dtDrops) end
end
local _, dtGroups = rowsOf("npcknown:901", "Drops, in groups (Drop Tables)")
if not (dtGroups:find("cdt:groups=3", 1, true) and (dtGroups .. ","):find("item:159=1 of 2|2,", 1, true)) then
	problem("the wolf's Drops, in groups (Drop Tables): %s", dtGroups)
end
local _, dtBy2 = rowsOf("getdrop:159", "Dropped by (Drop Tables)")
if not dtBy2:find("cdt:opened:901=2 of 6|2|", 1, true) then problem("item 159's Dropped by (Drop Tables): %s", dtBy2) end
local _, dtByGroups = rowsOf("getdrop:159", "Dropped by, in groups (Drop Tables)")
if not dtByGroups:find("cdt:groups:901=1 of 2|2|", 1, true) then problem("item 159's Dropped by, in groups (Drop Tables): %s", dtByGroups) end
-- An unidentified quest's eligible window count is unknown.
local flagged
for _, r in ipairs((section("npcknown:901", "Drops, on its quest (EG Link)") or { rows = {} }).rows) do
	if r.key == "item:3000" then flagged = r.cols end
end
if not (flagged and flagged[1] == "2 quest drops" and (flagged[2] or "") == "") then problem("the quest-flagged item 3000: %s", flagged and table.concat(flagged, "|") or "none") end
-- values, never phrases (others', Drop Tables' and our own counts)
for _, key in ipairs({ "npc:901", "item:159", "npcknown:901", "npcloot:901" }) do
	for _, s in ipairs(SECTIONS_MADE(key)) do
		for _, r in ipairs(s.rows) do
			local words = (r.right or "") .. " " .. table.concat(r.cols or {}, " ")
			for _, phrase in ipairs({ "not said", "died", " a kill", "opened", " each", "looted", "with loot" }) do
				if words:find(phrase, 1, true) then problem("%s's %s row %s says %q: %s", key, s.label, tostring(r.key), phrase, words) end
			end
		end
	end
end
if not dtDrops:find("=2 of 6", 1, true) then problem("the wolf's Drops (Drop Tables): %s", dtDrops) end
local wolfSaid = {}
for _, r in ipairs(SECTIONS_MADE("npcknown:901")[1].rows) do wolfSaid[#wolfSaid + 1] = r.note or "" end
wolfSaid = table.concat(wolfSaid, " / ")
if not wolfSaid:find("counted 10 corpses, levels 10-12, 2 of them on the beta.", 1, true) then problem("the wolf's How we know of Drop Tables: %s", wolfSaid) end
-- the wolf's page: what it drops by name while few, else one door row to their list a level down
-- (every way's items, most often first, no rates); never a rate on the page
local wolfDrops = section("npc:901", "Drops")
local listed = SECTIONS_MADE("npcloot:901")
local many = listed[1] and listed[1].label == "Drops" and #listed[1].rows or 0
if not wolfDrops then problem("the wolf's page has no Drops")
elseif many > C.BookEntityModel.FEW then
	local door = wolfDrops.rows[1]
	if not (door.name == ("%d items"):format(many) and door.dest and door.dest.place.key == "npcloot:901" and (door.right or ""):find("…", 1, true)) then
		problem("the wolf's %d drops: %s %s", many, tostring(door.name), tostring(door.right))
	end
elseif #wolfDrops.rows < many then problem("the wolf's %d drops shown as %d rows", many, #wolfDrops.rows) end
for _, s in ipairs(SECTIONS_MADE("npc:901")) do
	for _, r in ipairs(s.rows) do if (r.right or ""):find("%", 1, true) then problem("the wolf's %s row %s gives a rate: %s", s.label, tostring(r.key), r.right) end end
end
if C.BookPlaces.thingName("npcloot:901") ~= C.BookPlaces.thingName("npc:901") .. ": what it gives" then problem("the wolf's drops' level is called %s", C.BookPlaces.thingName("npcloot:901")) end
local only = C.BookStore.catalogue.npcs[902]
if not (only and only.unseen and B.KindOf(only) == "creature") then problem("Drop Tables' creature 902: unseen %s", tostring(only and only.unseen)) end
local oit = only and C.BookPlaces.thingRow(only, MAP, true, 500, 500)
if not (oit and oit.placed and oit.placed.claimed and #oit.placed.areas == 1) then problem("Drop Tables' creature 902's place: %s", tostring(oit and oit.placed)) end
local _, dtBy = rowsOf("getdrop:159", "Dropped by (Drop Tables)")
if not (dtBy:find("1 of 4|", 1, true) and dtBy:find("2 of 6|", 1, true)) then problem("item 159's Dropped by (Drop Tables): %s", dtBy) end
local _, dtSkin = rowsOf("getskin:2934", "Skinned from (Drop Tables)")
if not dtSkin:find("2 of 2|", 1, true) then problem("item 2934's Skinned from (Drop Tables): %s", dtSkin) end
local dtCredit = false
for _, sec in ipairs(SECTIONS_MADE("credits:1")) do
	if sec.label:find("Forever Drop Tables", 1, true) and sec.right == "CC BY-SA 4.0" then dtCredit = true end
end
if not dtCredit then problem("the Credits page lists no Forever Drop Tables under CC BY-SA 4.0") end
-- the capabilities the Compendium provides (Provide.lua): who sells and drops an item, where a
-- thing stands, a search by name
local SRC, NAV = PROVIDED.itemSource, PROVIDED.nav
local ways = {}
for _, s in ipairs(SRC.sources(159) or {}) do ways[#ways + 1] = s.type .. ":" .. tostring(s.npc) end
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
		local oldItems, read = WC.Market.Items, C_Item.GetItemCount
		WC.Market.Items = function() error("Yours enumerated the auction catalogue") end
		C_Item.GetItemCount = function(id, bank)
			assert(id == 101, "requested an item not present in inventory")
			return read(id, bank)
		end
		UI.push(C.BookPlaces.list("market", nil, "Market"))
		frames(3)
		local got = {}
		for _, it in ipairs(WowCompanionCompendium.BookList.items()) do got[it.key] = it end
		while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
		WC.Market.Items, C_Item.GetItemCount = oldItems, read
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
	local e = C.BookStore.catalogue.npcs[907]
	if not (e and not e.unseen and e.claims) then problem("the glimpsed vendor: not seen, or no claim") else
		local GD = WowCompanionCompendium.BookGuide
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
-- Target and mark (the player's ask): on a creature's page in its Actions section (never buried in
-- passive Creature facts), the player's press: cross clicks the page's secure button, its macro the
-- creature's name as the game's client gives it, the target cleared first and the skull kept; none
-- for a creature only a player's record names; the button's macro never set in a fight
do
	local want = "/cleartarget\n/targetexact Creature 900\n/tm [@target,exists] !8"
	local own
	for _, sec in ipairs(SECTIONS_MADE("npc:900")) do if sec.label == "Actions" then own = sec end end
	local r = own and own.rows[1]
	if not (r and r.key == "target" and r.kind == "command" and r.name == "Target and mark" and r.action.macro == want) then
		problem("npc 900's first Actions row: %s %s", tostring(r and r.key), tostring(r and r.action and r.action.macro))
	end
	CompendiumEGLink.npc[906] = "Claimed Ghost\t\tH\t30\t30\t0\tHumanoid\t\t" .. MAP .. ",550,560\t\t\t1\t2\t1\t3\t\tH5"
	if C.NpcName(906) ~= "Claimed Ghost" or C.BookEntityModel.targetMacro(906) ~= nil then
		problem("a creature only EG Link names: %s, its macro %s", C.NpcName(906), tostring(C.BookEntityModel.targetMacro(906)))
	end
	UI.push(C.BookPlaces.thing("npc:900"))
	frames(2)
	WowCompanionCompendium.BookList.layAll()
	for i, idx in ipairs(WowCompanionCompendium.BookList.stops()) do if WowCompanionCompendium.BookList.items()[idx].key == "target" then WowCompanionCompendium.BookList.choose(i) end end
	do
		local armed, up = BOOKPAGE.pad.crossDown(), BOOKPAGE.pad.crossUp()
		if armed ~= "armed" or not up or up.macro ~= want then
			problem("cross on Target and mark armed=%s, its macro %s", tostring(armed), tostring(up and up.macro))
		end
	end
	local said
	for _, p in ipairs(BOOKPAGE.pad.prompts()) do if p[1] == "PAD1" then said = p[2] end end
	if said ~= "Target and mark" then problem("the legend's cross on Target and mark says %s", tostring(said)) end
	-- Controller binding and direct mouse hardware action are distinct; neither uses a footer proxy.
	MOUSE = true
	WowCompanionCompendium.BookRedraw()
	local target
	for _, b in pairs(WowCompanionCompendium.BookList.painted()) do if b.entry.key == "target" then target = b end end
	local press = target and target.surface
	if not (press and press:IsShown() and target.entry.action.macro == want and press:GetParent() ~= target) then problem("mouse action not attached off-row to the named row") end
	if #BOOKPAGE.pad.prompts() ~= 0 then problem("mouse command still offered in the footer") end
	MOUSE = false
	WowCompanionCompendium.BookRedraw()
	for i, idx in ipairs(WowCompanionCompendium.BookList.stops()) do if WowCompanionCompendium.BookList.items()[idx].key == "target" then WowCompanionCompendium.BookList.choose(i) end end
	InCombatLockdown = function() return true end
	if BOOKPAGE.pad.crossDown() ~= nil or BOOKPAGE.pad.crossUp() ~= nil then problem("the press's macro armed in a fight") end
	InCombatLockdown = function() return false end
	while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
	-- Header service indicators on Compendium: left end, same place & size as every other tab,
	-- count restored to -HEAD_END at right, and no overlap at all 3 window widths (Home and deep crumbs)
	(function()
		local ahOn, mailOn, mailNew = false, false, true
		WC.Style.HeadIndicator({ key = "house", order = 1, icon = [[Interface\Icons\INV_Hammer_15]], state = function() return ahOn end })
		WC.Style.HeadIndicator({ key = "mail", order = 2, icon = [[Interface\Icons\INV_Letter_15]], state = function() return mailOn, mailNew end })
		local ind = UI.header.indicators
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
			local wasW = UI.page.host.head.w
			local function checkHeader(label, bandW)
				local cntPt = UI.header.state.pts and UI.header.state.pts.RIGHT
				local cntDx = cntPt and cntPt[1] or 0
				if not (cntPt and cntDx == -WC.Style.HEAD_END) then
					problem("Compendium %s at %d: count right end not restored to -HEAD_END", label, bandW)
				end
				local cntRight = bandW + cntDx
				local cntLeft = (UI.header.state.text or "") ~= "" and (cntRight - UI.header.state:GetStringWidth()) or cntRight
				local firstLeft = indMarkRight
				if UI.header.back:IsShown() then
					local bp = UI.header.back.pts and UI.header.back.pts.LEFT
					local bx = bp and bp[1] or 0
					if bx < indMarkRight then
						problem("Compendium %s at %d: back chevron overlaps indicators (%g < %g)", label, bandW, bx, indMarkRight)
					end
					firstLeft = bx + UI.header.back:GetWidth()
				end
				local prevEnd = firstLeft
				local lastEnd = firstLeft
				for _, b in ipairs(UI.header.trail.buttons) do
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
				UI.page.host.head.w = bandW
				-- Home (depth 1) with count at right
				while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
				WowCompanionCompendium.BookRedraw()
				checkHeader("Home", bandW)
				-- Deepest breadcrumb stack with long names + list count at right
				WowCompanionCompendium.BookNav:Push({ id = "test:zones", kind = "list", title = "Zones" })
				WowCompanionCompendium.BookNav:Push({ id = "test:zone", kind = "list", title = "Eastern Plaguelands" })
				WowCompanionCompendium.BookNav:Push({ id = "test:npc", kind = "list", title = "Quartermaster Miranda Breechlock" })
				WowCompanionCompendium.BookNav:Push({ id = "test:all", kind = "list", title = "All 42 wares of the Argent Dawn" })
				UI.model = { count = 1234, right = "1,234 items" }
				UI.header.back:Show()
				WowCompanionCompendium.BookRedraw()
				checkHeader("deep", bandW)
				while WowCompanionCompendium.BookNav:Depth() > 1 do WowCompanionCompendium.BookNav:Pop() end
			end
			UI.page.host.head.w = wasW
			UI.header.back:Hide()
			WowCompanionCompendium.BookRedraw()
		end
	end)()
end
-- one thing in two places of a list (an item a creature drops and is skinned for: the Chat tab's
-- panel lit both, the player's screenshot of 2026-12-10): two rows, one lit, the cursor walking from
-- one to the other; on the second, it stays there as a row comes above them, and through a level
-- in and back out
do
	local of, place = C.BookListModel.of, C.BookPlaces.thing("npcloot:901")
	local function row(key, name, way) return { key = key, name = name, way = way, dest = WC.Row.Place(C.BookPlaces.thing(key)) } end
	local items = { { heading = "Drops" }, row("item:159", "Claimed Cloth", "drop"), row("item:101", "Priced", "drop"),
		{ heading = "Skinned" }, row("item:159", "Claimed Cloth", "skin") }
	C.BookListModel.of = function(ent) if ent.place.id == place.id then return { items = items } end return of(ent) end
	while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
	UI.push(place)
	frames(2)
	local function under() return WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[WowCompanionCompendium.BookList.selected()] or 0] end
	local function lit()
		local n = 0
		for _, b in pairs(WowCompanionCompendium.BookList.painted()) do if b.isLit then n = n + 1 end end
		return n
	end
	local pad = BOOKPAGE.pad
	while WowCompanionCompendium.BookList.selected() > 1 do pad.move(0, -1) end
	if not (under() and under().way == "drop" and lit() == 1) then problem("twice: the cursor not on the drop row alone (%d lit)", lit()) end
	pad.move(0, 1)
	pad.move(0, 1)
	if not (under() and under().way == "skin" and lit() == 1) then problem("twice: the cursor not on the skinned row alone (%d lit)", lit()) end
	items = { { heading = "Drops" }, row("item:150", "Come since", "drop"), row("item:159", "Claimed Cloth", "drop"),
		row("item:101", "Priced", "drop"), { heading = "Skinned" }, row("item:159", "Claimed Cloth", "skin") }
	WowCompanionCompendium.BookRedraw()
	if not (under() and under().way == "skin" and lit() == 1) then
		problem("twice: a row come above moved the cursor off the skinned row onto %s's %s row", tostring(under() and under().key), tostring(under() and under().way))
	end
	pad.crossDown()
	frames(2)
	if WowCompanionCompendium.BookNav:Top().place.id == place.id then problem("twice: cross on the skinned row went nowhere") end
	UI.pop()
	frames(2)
	if not (under() and under().way == "skin" and lit() == 1) then problem("twice: back from the item, the cursor not on the skinned row") end
	C.BookListModel.of = of
	while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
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
-- a refusal's words, a difficulty's name, a variant's name, a craft's colour
ERR_USE_LOCKED_WITH_SPELL_S = "Requires %s"
GetDifficultyInfo = function(d) if d == 1 then return "Normal" end end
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
        for want in ("of 87", "SKINNING", "IN GROUPS", "between", "Kill worth", "Unseen under",
                     # the Haul (the window design, 2.5): Home's row, its runs, a zone's haul, an object's openings
                     "Haul", "FROM KILLS", "GATHERED", "This session", "All time", "unpriced", "YOUR HAUL HERE", "MINED",
                     # the market (the window design, 2.1 to 2.3): Home's row, the Market list, an item's prices
                     "Market", "IN YOUR BAGS", "Most left", "PRICE", "History", "Usual", "Last scan", "never read",
                     # an item's Yours: equipped, bags and bank each said apart; the Market's Yours by place
                     "1 equipped", "11 in bags", "3 in bank", "IN YOUR BANK"):
            if not any(isinstance(t, str) and want in t for t in uniq):
                problems.append("no creature page said %r" % want)
    return uniq, problems, set(book_views.keys()), int(count)


# What is still arriving, said once (the player, 2026-12-04: "why is there both 'reading the
# marketplace' and 'finding where things stand'? also as soon as the former loads, the entire list
# of results disappears"; 2026-12-09: "loading bars ability to get into bad states, double loading
# bars that wait on multiple states, and the presentation state of the layout(s) during loading"). In
# a fresh world the page's readers (the journal, the search's index, the places, the market:
# C.BookStore.loading.R) are held back and let go one at a time, in every order, while the page turns between
# Find, the Market's Most left (more items than a view holds) and Nearby each frame. The page's one
# status is its band's bar: it names one reader, the first the place waits on; no row says a status;
# a list held for what it waits on says so (never an empty page saying nothing); nothing arriving
# shows none; the bar never goes back while the same reader leads, and never stands full while it
# still waits; a place that once showed rows never shows none again, and the rows it showed stay, in
# their order.
LOADING = r"""
local C = HarvestChecklist
local UI, nav = WowCompanionCompendium.BookUI, WowCompanionCompendium.BookNav
-- the market: more items than a view holds, each leaving the listings daily, so its read takes frames
local ids = {}
for i = 1, 240 do ids[i] = 5000 + i end
WC.Market.Items = function() return ids end
WC.Market.Evidence = function(h, id) return { perDay = id % 7 + 1 } end
local function frames(n)
	for _ = 1, n do TICK(0.02) end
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
local solve, index = C.BookStore.solve, C.BookIndex.work
C.BookStore.solve = function(...) if not held.places then return solve(...) end end
C.BookIndex.work = function(...) if not held.search then return index(...) end end
local NAMES = { ["Reading the market"] = "market" }
for _, r in ipairs(C.BookStore.loading.R) do
	local name, work = NAMES[r.words], r.work
	if name and work then r.work = function(ent) if held[name] then return false end return work(ent) end end
end
local MK = C.BookMarket
-- an item's price facts are the preview's own rows, made in one place: a Market row carries none of
-- them (it carried them too and the preview said every fact twice), each fact has one row, and laid
-- twice the preview shows them once
do
	local f = { cheapest = 1900, up = 10, usualLo = 1985, usualHi = 5100, perDay = 4, read = time() - 2500, house = "Horde" }
	local row = C.BookListModel.marketRow(5001, f)
	row = C.BookListModel.resolve(row)
	if row.whyLines then problem("a Market row carries %d lines of its own beside the preview's facts", #row.whyLines) end
	local rows, seen = MK.priceRows(f), {}
	for _, r in ipairs(rows) do
		if seen[r[1]] then problem("the price facts say %s twice", r[1]) end
		seen[r[1]] = true
	end
	if not (seen["Last scan"] and seen.Usual and seen.Leaves and seen.Read) then problem("the price facts lack a row") end
	local sm = WowCompanionCompendium.BookPreview.factSummary()
	sm:Set(rows, 0, 0, WowCompanionCompendium.BookPreview.frame():GetWidth())
	sm:Set(rows, 0, 0, WowCompanionCompendium.BookPreview.frame():GetWidth())
	local shown = 0
	for _, z in ipairs(sm.items) do if z.label:IsShown() then shown = shown + 1 end end
	if shown ~= #rows then problem("laid twice, the preview shows %d fact rows for %d facts", shown, #rows) end
	sm:Hide()
end
local done = {
	journal = function() return C.Ready() end,
	-- (the search's index and the places are made from the journal: let go before it is read, each
	-- waits on it, and finishes once it is)
	search = function() return C.BookIndex.built or not C.Ready() end,
	places = function()
		for _, r in ipairs(C.BookStore.loading.R) do
			if r.words == "Finding where things stand" then return not r.pending(nav:Top(), WowCompanionCompendium.BookReader()) end
		end
	end,
	market = function() return MK.made ~= nil and MK.made.gone ~= nil end,
}
-- the places turned through: Home, the Market's Most left, Nearby
local turn = {}
for i, m in ipairs(WowCompanionCompendium.BookModes) do
	if m.home or (m.set == "market" and m.filter == "gone") or (m.set == "nearby" and m.filter == "all") then turn[#turn + 1] = i end
end
local everRows, at = {}, 0
local bars = {} -- place -> { lead, share, full }: its status as last seen (each place its own wait)
local homeLaid -- Home's rows and their tops as first drawn
local function look(where)
	local model, words, share = UI.model, WowCompanionCompendium.BookReader().state()
	for _, it in ipairs(WowCompanionCompendium.BookList.items()) do
		if it.note and (it.note:find("^Still") or it.note:find("[Rr]eading") or it.note:find("[Ff]inding") or it.note:find("[Bb]uilding")) then
			problem("%s: a row says a status (%s)", where, it.note)
		end
	end
	if words and words:find(",") then problem("%s: one status names more than one wait: %s", where, words) end
	if model.waiting and not UI.header.progress.shown then problem("%s: a list held for what it waits on says nothing", where) end
	if words and not UI.header.progress.shown then problem("%s: waiting on %s, no status shown", where, words) end
	local _, _, writing = C.ReadProgress()
	local saving = writing and not writing.ended and not writing.error
	if not words and not saving and UI.header.progress.shown and not UI.header.progress.ending then problem("%s: a status shown with nothing arriving", where) end
	if UI.header.progress.shown and UI.header.state.shown and (UI.header.state.text or "") ~= "" then problem("%s: the status and a count both in the band", where) end
	local key = tostring(nav:Top().place.set or nav:Top().place.kind) .. ":" .. tostring(nav:Top().filter)
	-- Home holds still while its values arrive: the same rows, each where it was
	if nav:Top().place.kind == "home" and not C.BookIndex.asked() then
		local laid = {}
		for i = 1, #WowCompanionCompendium.BookList.stops() do
			local it, slot = WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[i]], WowCompanionCompendium.BookList.slotOf()[i]
			laid[i] = tostring(it and it.key) .. "@" .. tostring(slot and slot.top)
		end
		laid = table.concat(laid, " ")
		if homeLaid and laid ~= homeLaid then problem("%s: Home's rows moved while its values arrived: %s / %s", where, homeLaid, laid) end
		homeLaid = homeLaid or laid
	end
	-- the bar: never back while the same reader leads in one wait (a place shown anew is a wait of its
	-- own), never full for long while it still waits
	local b = bars[key] or { full = 0 }
	bars[key] = b
	local wait = WowCompanionCompendium.BookReader().place
	if words and words == b.lead and wait == b.wait and share < b.share then problem("%s: %s's bar went back (%d to %d)", where, words, b.share, share) end
	b.wait = wait
	if words and share >= 1000 then b.full = b.full + 1 else b.full = 0 end
	if b.full > 2 then problem("%s: %s's bar full and still waiting", where, words) end
	-- and it moves with the work it waits on: a place it asked for found, the bar on (the player,
	-- 2026-12-05: "progress bars freeze")
	local found, asked, places = 0, 0, C.BookStore.places
	for k in pairs(WowCompanionCompendium.BookReader().awaited) do
		asked = asked + 1
		if places[k] ~= nil then found = found + 1 end
	end
	if words == "Finding where things stand" and b.lead == words and asked == b.asked and found > (b.found or 0) and share <= b.share and share < 1000 then
		problem("%s: a place it waits on found, the bar held at %d", where, share)
	end
	b.lead, b.share, b.found, b.asked = words, share or 0, found, asked
	local stops = #WowCompanionCompendium.BookList.stops()
	if everRows[key] and stops == 0 then problem("%s: %s showed rows, now none", where, key) end
	-- Rows stay in order within each phase; Nearby re-groups once when places settle (preserving every row).
	local now, pos, allKeys = {}, {}, {}
	local settled = not (nav:Top().order and nav:Top().order.settled == false)
	for _, it in ipairs(WowCompanionCompendium.BookList.items()) do
		if it and it.key and not it.heading then allKeys[it.key] = true end
	end
	for i, s in ipairs(WowCompanionCompendium.BookList.stops()) do
		local it = WowCompanionCompendium.BookList.items()[s]
		now[i] = it and it.key
		if it and it.key then pos[it.key] = i end
	end
	local was = everRows[key]
	if was then
		if not was.settled and settled then
			for _, k in ipairs(was) do
				if not allKeys[k] then problem("%s: %s's row %s went on settle", where, key, k) break end
			end
		else
			local last = 0
			for _, k in ipairs(was) do
				local p = pos[k]
				if not p then problem("%s: %s's row %s went", where, key, k) break end
				if p < last then problem("%s: %s's rows moved (%s)", where, key, k) break end
				last = p
			end
		end
	end
	if stops > 0 then now.settled = settled; everRows[key] = now end
	-- a list's frames are what its view holds, never one a row (the Market's 7,597 made 7,597)
	local shownRows = 0
	for _, b in ipairs(WowCompanionCompendium.BookList.pool()) do if b.shown then shownRows = shownRows + 1 end end
	local bound = math.ceil(3 * WowCompanionCompendium.BookList.viewH() / 20 + 2) * math.max(1, math.floor((WowCompanionCompendium.BookList.contentFrame():GetWidth() - 8) / 76))
	if shownRows > bound then problem("%s: %d row frames for %d rows, a view %d high", where, shownRows, stops, WowCompanionCompendium.BookList.viewH()) end
end
WINDOW = CreateFrame("Frame")
BOOKPAGE:Show()
local steps = 0
local function step(where)
	at = at % #turn + 1
	WowCompanionCompendium.BookMode(turn[at])
	frames(1)
	look(where)
	-- and now and then a few frames on the place, one wait, its bar on
	steps = steps + 1
	if steps % 7 == 0 then
		for _ = 1, 4 do
			frames(1)
			look(where .. ", held")
		end
	end
end
-- the bar follows the work (the player, 2026-12-05: "progress bars freeze"): while the places are
-- let go and the journal is read, every place solved moves the bar, and a hidden page's wait ends
-- (reopened, the bar is never held at the share of the wait before)
for k, name in ipairs(ORDER) do
	held[name] = false
	local n = 0
	while not done[name]() and n < 4000 do
		local solves = C.BookStore.solves
		step(("%s let go (%d of %d)"):format(name, k, #ORDER))
		local words, now = WowCompanionCompendium.BookReader().state()
		if name == "places" and n == 3 and C.Ready() and words then
			BOOKPAGE:Hide()
			BOOKPAGE:Show()
			local _, after = WowCompanionCompendium.BookReader().state()
			if after and now and after > now and C.BookStore.solves == solves then
				problem("reopened: the bar at %d of 1000, held from before (%d) with nothing solved", after, now)
			end
		end
		n = n + 1
	end
	if not done[name]() then problem("%s let go: not done in 4000 frames", name) end
end
-- everything let go: each place settles with rows and no status
for _, i in ipairs(turn) do
	WowCompanionCompendium.BookMode(i)
	for _ = 1, 400 do
		if not C.BookStore.finding() then break end
		frames(1)
	end
	frames(1)
	look("all let go")
	if #WowCompanionCompendium.BookList.stops() == 0 then problem("all let go: %s shows no rows", nav:Top().place.set) end
	if WowCompanionCompendium.BookReader().state() then problem("all let go: %s still says %s", nav:Top().place.set, WowCompanionCompendium.BookReader().state()) end
end
C.Records.Reader = reader
return problems
"""


def startup_page():
    lua, _ = setup(20261207, plant=True, claims=True)
    lua.execute("""
        function startupFrame(dt) TICK(dt, true) end
    """)
    return lua


def hidden_loading():
    """The hidden tab runs claims and prewarms the current zone's places without building the search-names catalogue."""
    lua = startup_page()
    return lua.execute("""
        local c = HarvestChecklist
        c.Read(); c.BookStore.wake()
        local solves = c.BookStore.solves
        for i = 1, 6000 do
            startupFrame(1/60)
            if c.BookStore.known() and c.BookIndex.built and c.BookStore.during and c.BookStore.during.warmed then
                return c.BookStore.solves > solves and not c.BookIndex.namesJob
            end
        end
        return false
    """)


def idle_page():
    """The open page's work is never held behind the loading behind it: while Home loads beside the
    claims, the index and the current zone's prewarm, no step of a lower tier (ready[1..3]) starts
    while a step of the page's own (ready[0]) waits, unless a reader advances it on its own deadline
    (WC.Step). Once Home has settled, visibility alone must not keep the work runner awake."""
    lua = startup_page()
    lua.execute("""
        local K = WC.Kept("Background")
        local watched, direct, ownSteps, laterSteps, bothQueued = setmetatable({}, {__mode = "k"}), 0, 0, 0, 0
        local function watch(n)
            if watched[n] then return end
            watched[n] = true
            local step = n.step
            n.step = function(...)
                if n.tier == 0 then ownSteps = ownSteps + 1
                elseif direct == 0 then
                    laterSteps = laterSteps + 1
                    assert(K.ready[0].head == nil, ("%s (tier %s) ran while the page's %s waited"):format(
                        tostring(n.key), tostring(n.tier), tostring(K.ready[0].head and K.ready[0].head.key)))
                end
                return step(...)
            end
        end
        local schedule, stepNow = WC.Schedule, WC.Step
        WC.Schedule = function(n, tier) watch(n) return schedule(n, tier) end
        WC.Step = function(n, stop) direct = direct + 1; local done = stepNow(n, stop); direct = direct - 1; return done end
        for t = 0, 3 do local n = K.ready[t].head; while n do watch(n); n = n.next end end
        BOOKPAGE:Show()
        local c = HarvestChecklist
        for i = 1, 6000 do
            if K.ready[0].head and (K.ready[1].head or K.ready[2].head or K.ready[3].head) then bothQueued = bothQueued + 1 end
            startupFrame(1/60)
            if c.BookStore.known() and c.BookIndex.isBuilt() and not c.BookStore.finding()
                and not K.runner:IsShown() then
                assert(ownSteps > 0 and laterSteps > 0 and bothQueued > 0, ("page steps %d, later steps %d, updates with both %d"):format(ownSteps, laterSteps, bothQueued))
                WC.Schedule, WC.Step = schedule, stepNow
                local frames = WC.WorkStats.frames
                startupFrame(1/60)
                assert(WC.WorkStats.frames == frames and not K.runner:IsShown())
                return
            end
        end
        error("settled Home still schedules background work")
    """)


def cold_search():
    """Typing before the catalog loads is answered as the index grows (a partial answer says so: the
    count's "so far"), and the whole index's answer holds the recorded item without typing again."""
    lua = startup_page()
    return lua.execute("""
        local c = HarvestChecklist
        local fx = c.BookIndex
        local tried, work = false, c.BookStore.searchWork
        c.BookStore.searchWork = function()
            if fx.job and not fx.built then tried = true end
            return work()
        end
        local index = fx.work
        fx.work = function(...) if tried then return index(...) end end
        BOOKPAGE:Show()
        fx.search("claimed cloth")
        for i = 1, 6000 do
            startupFrame(0.05)
            if fx.query == "claimed cloth" and fx.built and not fx.job and not fx.regrow then
                if not tried or fx.want ~= fx.query then return false end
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
    look = lua.eval("HarvestChecklist.BookLayers.LOOK")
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
    core = os.path.join(ROOT, "addon", "WowCompanion", "StyleTip.lua")
    readers = [(core, r"local function shown\(v\)\n(.*?)\nend"),
               (os.path.join(ADDON, "Game.lua"), r"local function known\(v\)\n(.*?)\nend"),
               (os.path.join(ADDON, "Game.lua"), r"local function bool\(v\)\n(.*?)\nend"),
               (os.path.join(ROOT, "addon", "Harvest", "Core.lua"), r"function H\.ReadOr\(site, absent, v\)\n(.*?)\nend")]
    for path, pattern in readers:
        text = open(path, encoding="utf-8").read().replace("\r\n", "\n")
        if path.endswith("Core.lua") and not re.search(r"function H\.Read\(site, v\)\s+return H\.ReadOr\(site, nil, v\)\s+end", text):
            problems.append("secret first: H.Read must delegate its untouched value to ReadOr")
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
    print(f"Checklist seed {seed}", flush=True)
    rnd = random.Random(seed)
    problems, kinds, texts = secret_first(), set(), 0
    if not hidden_loading():
        problems.append("hidden tab: claims or current zone prewarm did not finish, or search names ran early")
    idle_page()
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
    repeat = min(1, len(jobs) - 1)
    jobs += [(601491366, False), (775365019, False), (661718012, False), (258380279, False),
             (1045363872, False), (788754710, False)]
    # and the first random world again, in a Lua state of its own: a seed draws the same words every
    # time (Nearby's and Home's walks once asked the places in their entries' addresses' order, which
    # differ from state to state, and the same seed failed different worlds from run to run)
    again = len(jobs)
    jobs.append(jobs[repeat])
    # and the page's readers let go in every order (LOADING)
    orders = list(itertools.permutations(["journal", "search", "places", "market"]))
    with multiprocessing.Pool(max(1, min(int(os.getenv("WC_TEST_WORKERS", "4")), (os.cpu_count() or 2) - 1))) as pool:
        waits = pool.map_async(loading, orders)
        claimed = pool.apply_async(claims_world, (rnd.randrange(1 << 30),))
        results = pool.starmap(world, jobs)
        problems.extend(claimed.get())
        for found in waits.get():
            problems.extend(found)
    if sorted(map(str, results[again][0])) != sorted(map(str, results[repeat][0])) or results[again][3] != results[repeat][3]:
        problems.append("world drawn twice from its seed %d drew different words (%d and %d texts): a walk in an order "
                        "that is not the seed's" % (jobs[repeat][0], results[repeat][3], results[again][3]))
    for i, (shown, world_problems, views, count) in enumerate(results[:again]):
        listed |= views
        texts += count
        problems.extend("world %d seed %d: %s" % (i, jobs[i][0], p) for p in world_problems)
        for text in shown:
            # the item page's design (player/research/presence-user-first-2026-12-08.md) says these as they are
            text = DESIGN_WORDS.sub("", text)
            m = BANNED.search(text) or WORDY.search(text)
            if m:
                problems.append("world %d shows %r: %s" % (i, m.group(0), text))
    for want in ("all", "vendor", "trainer", "giver", "service", "creature", "object", "todo"):
        if want not in listed:
            problems.append("the Compendium's %s list never held a row in %d worlds" % (want, worlds))
    for p in problems[:60]:
        print("FAIL", p)
    print("%d worlds, seed %d: %d texts drawn, %s" % (worlds, seed, texts, "ok" if not problems else "%d problems" % len(problems)))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
