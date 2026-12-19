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
	return t
end
-- Returning can reorder nearby rows. Each press must preserve membership.
local function held()
	WowCompanionCompendium.BookList.layAll()
	local t = keys()
	table.sort(t)
	return table.concat(t, ",")
end
local function checkRows(where)
	local list = WowCompanionCompendium.BookList
	local rows, entries = list.painted(), list.items()
	local lit = 0
	for i = 1, #list.stops() do
		if rows[i] and rows[i].lit.shown then lit = lit + 1 end
	end
	if lit ~= 1 then problem("%s: %d rows lit", where, lit) end
	local tables, ids = {}, {}
	for i, e in ipairs(entries) do
		if tables[e] then problem("%s: rows %d and %d are one table", where, tables[e], i) end
		tables[e] = i
		local id = WC.Style.Ident(entries, i)
		if e.key ~= nil and id == nil then problem("%s: row %d has no identity", where, i) end
		if id ~= nil then
			if ids[id] then problem("%s: rows %d and %d are both %s", where, ids[id], i, tostring(id)) end
			ids[id] = i
		end
	end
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
			checkRows(where)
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
	local was = table.concat(keys(), ",")
	for _, idx in ipairs(WowCompanionCompendium.BookList.stops()) do
		local e = WowCompanionCompendium.BookList.items()[idx].e
		if e and e.npc then HARVEST_ON({ kind = "unit", via = "plate", npc = e.npc, map = MAP, x = 400, y = 600, reaction = 5 }) end
	end
	frames(3)
	local now = table.concat(keys(), ",")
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
	local firstBefore = FX.HomePicks()[1].key
	FX.SetHomePick(1, "battlemaster")
	if FX.HomePicks()[1].key ~= firstBefore then problem("find: browse-only battlemaster entered Home nearest grid") end
	for _, p in ipairs(FX.HOME_PICKS) do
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
assert(not next(problems),table.concat(problems,"\n"))
assert(not next(LEAKS),table.concat(LEAKS,", "))
local look=C.BookLayers.LOOK
for k,min in pairs({fog=.55,area=.33,areaEdge=.95,roam=.28,roamEdge=.95}) do assert(look[k][4]>=min,k) end
for k,min in pairs({dimAlpha=.85,dimSize=12,arrow=20,edge=1}) do assert(look[k]>=min,k) end
if WEST then
    local m=C.Map(MAP)
    local p=C.Places.Places(C.Facts(),MAP,m,7)
    assert(p.moved and p.atOnce==2)
    local away,off=C.Elsewhere(MAP),C.Off(MAP)
    for cell=0,m.cols*m.rows-1 do
        local east=(cell%m.cols+1)*C.Grid.CELL
        if east<=WEST*MW-1600/3/64 then assert(off[cell]=="elsewhere" and away[cell]==77,cell) end
        if east>WEST*MW+1600/3/64 then assert(off[cell]~="elsewhere",cell) end
    end
end
local seen,words={},{}
for _,t in ipairs(SHOWN) do if not seen[t] then seen[t]=true words[#words+1]=t end end
table.sort(words)
return {words=words,count=#SHOWN,views=views}
