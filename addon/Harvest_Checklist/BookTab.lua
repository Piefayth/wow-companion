-- Compendium owns the stack, input and incremental updates. BookList lays out
-- the visible rows. BookPreview paints the picture and the facts below it.
-- One place fills the page at a time, and the places are a stack (Nav.lua): Home at the bottom;
-- cross on a row pushes the place it names, circle pops one; nothing else changes depth.
-- The page holds one Blizzard cursor stop. Up and down walk its rows. Left and right
-- walk tiles, change a filter or switch the preview. Cross acts or enters, circle goes
-- back, square guides and triangle opens More.
-- With the mouse a door, a tile or a command is lit while the pointer is on it, the preview
-- showing it, and one click goes in or acts; it is never selected. A record selects on one
-- click, stays lit and opens on two. Its preview offers Open, Guide me and Show on map where
-- available. Right-click opens More. A record under the pointer shows its tooltip and leaves the
-- selection in place.
-- Keep the visible order while coverage grows. Distances tick in place.
local C = HarvestChecklist
local Src = C.Sources
if not (Src.Companion() and Src.Companion().AddTab) then return end

local B, R = C.Book, C.Game
local S = WC.Style
local Fmt, Store, FX, MK = C.BookFormat, C.BookStore, C.BookIndex, C.BookMarket
local P, Item, List = C.BookPlaces, C.BookItemModel, C.BookListModel
local Map, GD, L = C.BookMap, C.BookGuide, Store.loading
local Rows, Preview, Row = C.BookList, C.BookPreview, WC.Row
local E, MP = Map.E, Map.MP
local nav = C.BookNav or WC.Nav.New(P.home())
C.BookNav = nav
local UI = WC.Kept("HarvestChecklist/BookTab")
C.BookUI = UI
local firstLoad = UI.mount == nil
if firstLoad then
	UI.touched, UI.rowSaid, UI.editor = {}, {}, {}
	UI.pinShown, UI.fogShown, UI.fogLaid = {}, 0, {}
	UI.name = "Compendium"
	WC.RowOwner(UI.name, UI)
	Map.bind(UI, nav)
	Rows.bind(UI, nav)
end
local Editor, touched, rowSaid = UI.editor, UI.touched, UI.rowSaid
local keyOf, player = Fmt.keyOf, Fmt.player
local whereWords, todosOf = Fmt.whereWords, Fmt.todosOf
local WELL_PAD = S.PANEL_PAD
local function window() local Comp = Src.Companion() return Comp and Comp.window and Comp.window() end

-- the rows column's width at the page's width (the design, section 6: one rule at every size)
local function split(w) return math.floor(math.max(240, math.min(340, w * 0.55))) end
-- what a row says, as one text: its name, its words at the right, its marks (a record draws the
-- page again only when this changed for a row of the place shown)
local function sig(it)
	return ("%s|%s|%s|%s|%s"):format(it.name or "", it.right or "", tostring(it.mark), tostring(it.offered), tostring(it.ready))
end
-- rowSaying(e): what e's rows in the place shown say now, nil where that place holds none: asked of
-- that one entry, never of the whole place (a record of each creature in a crowd would rebuild
-- every row for each); a thing's own page says something new for any record of it
local function rowSaying(e)
	local ent = nav:Top()
	local place = ent.place
	local key = keyOf(e)
	-- (Home's and Zones' counts are of everything: they are taken as the page is drawn, never
	-- again for each record, which in a crowd would count everything for each)
	if (place.kind == "home" and not FX.asked()) or place.set == "zones" then return rowSaid[key] end
	if place.set == "haul" or place.set == "haulhere" then
		local D = Src.Loot()
		return D and D.Haul and tostring(D.Haul("session")) or rowSaid[key]
	end
	if place.kind == "thing" then
		local owner = place.key
		if owner == key then return true end
		return rowSaid[key]
	end
	local pmap = UI.drawnMap
	local px, py = UI.drawnX, UI.drawnY
	local filter = ent.filter or "all"
	local row
	if place.set == "nearby" or place.set == "zone" then
		local map = place.set == "nearby" and pmap or place.arg
		if map and e.maps[map] and B.Holds(e, filter) then row = P.thingRow(e, map, map == pmap, px, py) end
	elseif place.set == "pick" then
		row = List.pickRow(e, FX.pick(place.arg), pmap, px, py)
	elseif place.kind == "home" then
		if FX.hits[key] then
			local here = pmap and e.maps[pmap]
			row = P.thingRow(e, here and pmap or nil, here and true or false, px, py)
		end
	elseif B.TASKS[place.set] then
		if pmap and e.maps[pmap] and B.Holds(e, "all") then
			local base = P.thingRow(e, pmap, true, px, py)
			local secs = {}
			for _, td in ipairs(todosOf(e, base.placed, place.set)) do
				if (filter == "all" or filter == td.key) and not secs[td.key] then secs[td.key] = true end
			end
			local words = {}
			for _, t in ipairs(B.TASKS[ent.place.set]) do if secs[t.key] then words[#words + 1] = t.key .. "|" .. sig(base) end end
			return #words > 0 and table.concat(words, ";") or nil
		end
	end
	return row and sig(row) or nil
end

-- A changed membership needs the whole list. A changed value only needs its row.
local REACHED = { dialog = true, vendor = true, trainer = true, offer = true, handin = true, kill = true, loot = true }
local paint = {key="Compendium paint",combat=true}
function paint.step()
	paint.frame = WC.WorkStats.frames
	if UI.page and UI.page:IsVisible() then
		if UI.listDirty then UI:Draw()
		elseif UI.heated then
			UI.heated = false
			UI.drawShown()
		end
	end
	return true
end
Store.OnDirty(function(kind, key, e, record, at)
	local place = nav:Top().place
	if kind=="list" and key and place.kind=="home" and FX.asked() and not FX.hits[key] then return end
	if kind == "geometry" then
		UI.heated = true
	elseif kind == "item" then
		wipe(Rows.kept)
		if Fmt.askedItems[key] then
			Fmt.askedItems[key] = nil
			UI.soon()
		end
	elseif kind == "quest" then
		UI.soon()
	elseif kind == "map" then
		if place.set == "zone" and place.arg == key then UI.listDirty = true end
	elseif kind == "evidence" then
		local sub = E.sub
		if sub and sub.e and (not key or sub.e.npc==key) and sub.map==e and UI.page and UI.page:IsVisible() then
			if Map.usesFused(sub) then Map.refresh = true
			elseif key then touched[keyOf(sub.e)] = true end
		end
	elseif kind == "rerank" then
		if place.kind == "home" then nav:Top().order = nil end
	elseif kind == "record" then
		if e then
			local said, saying = rowSaid[key], rowSaying(e)
			if said ~= saying then
				if said and saying then touched[key] = true else UI.listDirty = true end
			end
		end
		local guide = GD.cur
		if REACHED[record] and guide and guide.key == key and at and at >= guide.since then GD.found() end
	elseif kind == "place" then
		if not FX.asked() or place.kind~="home" or FX.hits[key] then touched[key] = true end
	else
		UI.listDirty = true
	end
	if (UI.heated or UI.listDirty) and UI.page and UI.page:IsVisible() then WC.Schedule(paint,0) end
end)
-- a place's name on the trail: an item's in its quality's colour
local function trailName(place)
	local name = P.name(place)
	local item = place.kind == "thing" and tonumber(place.key:match("^item:(%d+)$"))
	local colour = item and ITEM_QUALITY_COLORS[R.ItemQuality(item) or -1]
	return colour and (colour.hex .. name .. "|r") or name
end

function UI:Top() return nav:Top() end
function UI:Hover(b, on)
	if on or UI.hoverAt == b.stop then Rows.hover(on and b.stop or nil) end
end

-- Header actions belong to the place. Hover changes only the content below.
local function spellFacet(ent)
	return ent.place.set == "spells" and ent.filter ~= "recent"
end
local function header(ent)
	local place, model = ent.place, UI.model
	local kind, verbs = place.kind, {}
	if WC.Mouse() and kind ~= "map" and kind ~= "chart" then
		if spellFacet(ent) then
			verbs[#verbs+1] = { label = "Source · " .. (ent.source or "Any"), run = function() UI.showMore(UI.page.host.head, UI.more()) end }
		end
		local map = Map.mapOf(ent)
		local e, side
		if kind == "thing" then e, side = P.thingOf(place.key) end
		if kind == "home" or place.set == "nearby" or place.set == "zone" or side == "npc" or side == "object" then
			verbs[#verbs + 1] = { label = "Map", token = map, disabled = not (map and C.Map(map)),
				run = function() UI.openSubjectMap(map) end }
		end
		if side == "npc" and E.heatKey and E.heatKey.npc == e.npc then
			verbs[#verbs + 1] = { label = UI.heat and "Hide heat" or "Show heat", also = UI.heat and "Show heat" or "Hide heat",
				disabled = not (E.heatKey and e and E.heatKey.npc == e.npc), run = Map.toggleHeat }
		end
		if side == "item" and Src.Market() then
			verbs[#verbs + 1] = { label = UI.previewMap and "Prices" or "Map view", also = UI.previewMap and "Map view" or "Prices",
				disabled = not UI.previewChartable, run = function() UI.previewMap = not UI.previewMap end }
		end
		verbs[#verbs + 1] = Item.tryOn(place)
	end
	local count = kind == "list" and (model.right or model.count)
	local back = WC.Nav.BackLeaves(nav) and trailName(nav:Under().place) or nil
	UI.header:Draw(WC.Nav.Crumbs(nav, trailName), not UI.waiting and count and (type(count) == "number" and S.Count(count) or count) or "",
		nil, true, verbs, back)
end

-- The preview's Guide stays in the dock, whether its subject is a page or a row.
local function dock(ent)
	local over = Rows.overStop()
	local stop = not over and UI.sel
	local it = UI.items[UI.stops[stop] or 0]
	local ident = it and it.ident or ent.place.id
	local verbs = {}
	if it and it.kind == "thing" and it.dest then
		verbs[1] = { label = "Open", token = it.dest.place.id, run = function() UI.cross.Plain(it) end }
	end
	local words, key, held = GD.label()
	if words and not over then
		verbs[#verbs + 1] = { label = words, token = key, run = function()
			local now, subject, active = GD.label()
			if now == words and subject == key and active == held then GD.toggle() end
		end }
	end
	local map = it and (it.map or it.zone)
	if map and C.Map(map) then
		verbs[#verbs + 1] = { label = "Show on map", token = map, run = function() UI.openSubjectMap(map, it) end }
	end
	UI.dock:Lay(verbs, ident, UI.dockWidth)
end

function UI.drawShown()
	if UI.model and UI.model.loading then return end
	local ent = nav:Top()
	local kind = ent.place.kind
	if kind == "map" then Map.drawMapPlace(ent) else Rows.focus(); Preview.draw() end
	if WC.Mouse() and kind ~= "map" and kind ~= "chart" then dock(ent) else UI.dock.frame:Hide() end
	header(ent)
end

-- The rows of the things in keys made again in place (a record or a place of each since the page
-- was drawn): each row its words, icon and mark anew, the held order kept; the preview again when
-- the cursor's thing is among them; on the Map its pins. false when the place shown cannot be made
-- so (a thing's rows came or went, or the place is drawn only whole): the caller draws the page.
function UI.patch(keys)
	if not next(keys) then return true end
	local ent = nav:Top()
	local place = ent.place
	if place.kind == "chart" or place.set == "spells" then return true end
	if place.kind == "map" then
		for _, it in ipairs(UI.mapSet or {}) do
			if it.e and keys[keyOf(it.e)] then
				return false
			end
		end
		return true
	end
	if place.kind == "home" then
		-- Home counts and measures the things of the player's map only; its matches, while words are
		-- asked, what they hold
		local pmap = player()
		for key in pairs(keys) do
			local e = Store.entryOf(key)
			if e and ((pmap and e.maps[pmap]) or (FX.asked() and FX.hits[key])) then return false end
		end
		return true
	end
	if place.kind ~= "list" then
		-- a thing's page: drawn again when it is the thing's own
		local owner = place.key
		return not keys[owner or ""]
	end

	local byKey, byEntry = {}, {}
	for i, it in ipairs(UI.items) do
		if it.key then
			local same = byKey[it.key] or {}
			byKey[it.key], same[#same + 1] = same, i
			if it.e then
				local of = byEntry[keyOf(it.e)] or {}
				byEntry[keyOf(it.e)], of[it.key] = of, true
			end
		end
	end
	local relay, repaint
	for key in pairs(keys) do
		local e = Store.entryOf(key)
		local rows = e and List.rowsOf(nav:Top(), e)
		if rows == nil and e then return false end
		-- the rows it has shown and those it has now: the same keys, else the list is made again
		for k in pairs(byEntry[key] or {}) do if not (rows and rows[k]) then return false end end
		for k in pairs(rows or {}) do if not byKey[k] then return false end end
		for k, new in pairs(rows or {}) do
			for _, i in ipairs(byKey[k]) do
				if Rows.replace(i, new) then relay = true end
				if UI.slots[i] then repaint = true end
			end
		end
		if e then
			local said = rowSaying(e)
			if said ~= nil then rowSaid[key] = said end
		end
	end
	if relay then Rows.layRows() elseif repaint then Rows.paint() end
	if repaint then UI.drawShown() end
	return true
end

-- A refresh retires the previous quote, including when the house never answers.
function UI.priceVisit(place, refresh)
	if WC.InCombat() then
		if refresh or MK.visit and MK.visit.place ~= place then MK.visit = nil end
		UI.deferredQuote = place
		return
	end
	UI.deferredQuote = nil
	MK.priceVisit(place, refresh)
end
WC.KeptEvents("HarvestChecklist/Price", "PLAYER_REGEN_ENABLED", function()
	if UI.page and UI.page:IsVisible() and UI.deferredQuote == nav:Top().place then UI.priceVisit(UI.deferredQuote, true) end
end)

-- A checkpoint can outlive the foreground work. Show its progress
-- without holding the page open or delaying interaction.
local function progress(words,d,t,said)
	local bar = UI.header.progress
	if words then
		bar:Set(d,t,("%s  %s"):format(words,said))
	else
		local _,_,write = C.ReadProgress()
		if write and not write.ended and not write.error then
			words = ("Saving journal checkpoint  %d%%"):format(math.floor(100*write.done/write.total))
			bar:Set(write.done,write.total,words)
		end
	end
	bar:SetShown(words~=nil)
end
UI.draws = UI.draws or 0
local function draw()
	if not (UI.page and UI.page:IsVisible()) then return end
	UI.draws = UI.draws + 1

	local ent = nav:Top()
	L.W.at(ent)
	UI.priceVisit(ent.place)
	Item.retainWays(ent, ent.place)
	if ent.place.kind == "home" and ent.reorder and ent.order and ent.query == FX.query then FX.rerank() end
	local links
	local id = ent.place.kind == "thing" and tonumber(ent.place.key:match("^item:(%d+)$"))
	if id then
		local canOpen = Src.Companion().CanOpen
		links = { quote = MK.visit, buy = canOpen and canOpen("buy", id), sell = canOpen and canOpen("selling", id) }
	end
	local model = List.prepare(ent,links,"page")
	if model.after ~= ent.after then
		ent.after, ent.row = model.after, 1
		ent.cursor = not WC.Mouse() and model.query == ent.query and model.first or nil
		UI.vscroll, UI.restoreScroll = 0, 0
	end
	ent.order, ent.query, ent.shownRows, ent.reorder = model.order, model.query, model.shownRows, nil
	ent.place.items = nil
	UI.model = model
	local words, d, t, said = L.W.state()
	UI.waiting = words ~= nil
	progress(words,d,t,said)
	UI.arriving = UI.waiting or model.waiting or false
	L.W.log(UI.waiting)
	if WC.StartupMark and not UI.arriving then WC.StartupMark("Shown page settled", ent.place.id) end
	UI.listDirty,UI.heated = false,false
	UI.chipBar:SetShown(model.chips ~= nil)
	if model.chips then UI.chipBar:Set(model.chips, model.chip, UI.setFilter) end
	-- the body under the chips, Style.PANEL_PAD under them as they are under the page's top
	UI.body:ClearAllPoints()
	UI.body:SetPoint("TOPLEFT", 0, -(model.chips and UI.chipBar:GetHeight() + 2 * WELL_PAD or 0))
	UI.body:SetPoint("BOTTOMRIGHT")
	local onMap = ent.place.kind == "map"
	local onChart = ent.place.kind == "chart"
	local mode = onMap and "map" or onChart and "chart" or ent.place.kind == "home" and "home" or "list"
	if UI.wasMode ~= mode or UI.wasMouse ~= WC.Mouse() or UI.dockItems ~= model.items then
		UI.dockItems = model.items
		UI.wasMouse = WC.Mouse()
		UI.wasMode = mode
		UI.lay()
	end
	if not onMap then
		UI.mapTools:Hide()
		MP.stop(UI.mini)
		UI.fogMap = nil
		Map.drawFog()
	end
	UI.scroll:SetShown(not (onMap or onChart))
	UI.dark:SetShown(not (onMap or onChart))
	if onMap or onChart then
		UI.items = model.items
		UI.stops, UI.sel, UI.hoverAt = {}, 0, nil
		Rows.rowTip(nil)
		Store.follow("lookahead",1,{})
		Store.focus(nil)
		wipe(UI.painted)
		Preview.clear()
	else
		Rows.show(model.items, ent)
	end
	UI.drawShown()
	wipe(touched)
	UI.drawnMap, UI.drawnX, UI.drawnY = player()
	UI.drawnW, UI.drawnH = UI.page:GetWidth(), UI.page:GetHeight()
	-- (each entry's rows' words as rowSaying says them, from the rows just made: To do's a section
	-- each, in task order; a thing's page's are its own)
	wipe(rowSaid)
	if ent.place.set == "spells" then return end
	local secs = {}
	for _, it in ipairs(model.items) do
		local k = it.e and keyOf(it.e)
		if k and it.todo then
			secs[k] = secs[k] or {}
			secs[k][it.todo] = sig(it)
		elseif k and rowSaid[k] == nil then
			rowSaid[k] = sig(it)
		end
	end
	for k, by in pairs(secs) do
		local words = {}
		for _, t in ipairs(B.TASKS[ent.place.set]) do if by[t.key] then words[#words + 1] = t.key .. "|" .. by[t.key] end end
		rowSaid[k] = table.concat(words, ";")
	end
end
draw = WC.Perf.Wrap("Compendium", draw)
C.BookRedraw = function() draw() end -- the window test draws after sizing the trail

function UI:Draw() draw() end
function UI:Later() UI.drawShown() end

-- whether a row's words (or the preview's) would read differently with the player at x, y: the
-- page is drawn again for a move only then (a step that changes no distance shown draws nothing)
function UI.wordsMoved(map, x, y)
	if map ~= UI.drawnMap then return true end
	UI.wordsAt = { map = map, x = x, y = y }
	for _, b in ipairs(UI.rowPool) do
		local it = b:IsVisible() and b.entry
		if it then
			local words = Rows.words(it, map, x, y)
			if words and words ~= (b.words or it.where and it.cols[it.where] or it.right) then return true end
		end
	end
	local cur = UI.previewSubject
	if cur and cur.e and cur.map == map and cur.placed and UI.previewWhere and whereWords(cur.placed, x, y, true, true) ~= UI.previewWhere then return true end
	return false
end

function UI.retext(map, x, y)
	Rows.retext()
	UI.drawShown()
	UI.drawnX, UI.drawnY = x, y
end
-- The slide (the design, section 3: going in moves): the body comes in from the right over 0.15 s,
-- 24 units of travel with a fade, on a push; from the left on a pop. A change of filter, which is
-- not depth, does not slide.
local SLIDE, TRAVEL = 0.15, 24
UI.slider = UI.slider or CreateFrame("Frame")
local function slid(k)
	local ease = 1 - (1 - k) * (1 - k)
	UI.body:SetAlpha(ease)
	UI.shift:ClearAllPoints()
	UI.shift:SetPoint("TOPLEFT", UI.body, "TOPLEFT", UI.slideDir * TRAVEL * (1 - ease), 0)
	UI.shift:SetPoint("BOTTOMRIGHT", UI.body, "BOTTOMRIGHT", UI.slideDir * TRAVEL * (1 - ease), 0)
end
local function slideTick(self, dt)
	UI.slideT = UI.slideT + math.max(dt, 0)
	local k = math.min(1, UI.slideT / SLIDE)
	slid(k)
	if k >= 1 then self:SetScript("OnUpdate", nil) end
end
if UI.slider:GetScript("OnUpdate") then UI.slider:SetScript("OnUpdate", slideTick) end
function UI.slide(dir)
	UI.slideT, UI.slideDir = 0, dir
	slid(0)
	UI.slider:SetScript("OnUpdate", slideTick)
end
C.BookSlide = UI.slider -- the window test steps it

-- Moving through places -------------------------------------------------------------------------
-- the top entry's memory kept (its scroll), then a push: the place cross names, going in or across
-- (P.door; across forced: a path crumb's), across starting a new trail at the place's own path
local filters = {}
local function browse(place, options)
	nav:Push(place, options)
	local ent = nav:Top()
	if not ent.filter then ent.filter = place.filter or filters[place.id] end
end
function UI.push(place, across)
	nav:Top().scroll = UI.vscroll
	local depth = nav:Depth()
	across = across or P.door(nav:Top().place, place) == "across"
	browse(place, across and { across = true, path = P.pathOf(place) } or nil)
	Editor.done(true)
	UI.restoreScroll = nav:Depth() <= depth and nav:Top().scroll or 0
	if nav:Depth() <= depth then nav:Top().reorder = true end
	UI.slide(nav:Depth() > depth and 1 or -1)
	draw()
end
function UI.handBack()
	local from = nav.from
	nav:Reset()
	draw()
	from.back()
end
function UI.pop()
	if nav:ReturnTo() then return UI.handBack() end
	if nav:Depth() <= 1 then return end
	Editor.done(true)
	local ent = nav:Pop()
	ent.reorder = true
	UI.restoreScroll = ent.scroll
	UI.slide(-1)
	draw()
end
function UI.popTo(i)
	if i >= nav:Depth() then return end
	Editor.done(true)
	local ent = nav:PopTo(i)
	ent.reorder = true
	UI.restoreScroll = ent.scroll
	UI.slide(-1)
	draw()
end
-- a List's filter (its chips): the rows change at once, no slide; the order taken anew
function UI.setFilter(key)
	local ent = nav:Top()
	if ent.filter == key or (not ent.filter and key == "all") then return end
	filters[ent.place.id] = key
	ent.positions = ent.positions or {}
	ent.positions[ent.filter or "all"] = { cursor = ent.cursor, row = ent.row, scroll = UI.vscroll }
	local old = ent.positions[key] or {}
	ent.filter, ent.order, ent.cursor, ent.row, ent.shownRows = key, nil, old.cursor, old.row or 1, nil
	UI.vscroll, UI.restoreScroll = 0, old.scroll or 0
	draw()
end

-- Cross and its legend ask for the same entry, including the primary action
-- on a full-page picture. Secure commands carry their own macro in row.action.
local function current()
	local ent = nav:Top()
	if ent.place.kind == "chart" then
		if MK.visit then
			return Row.Command({ action = { words = "Refresh", wait = MK.visit.wait,
				fn = function() UI.priceVisit(ent.place, true) end } })
		end
	elseif ent.place.kind == "map" then
		local e = UI.mapChosen and UI.mapChosen.e
		if e then return Row.Thing({ dest = WC.Row.Place(P.thing(keyOf(e))) }) end
	else
		local it = UI.items[UI.stops[Rows.padStop() or 0]]
		if Row.IsStop(it) then return it end
	end
end

local function enter(it)
	if it.kind == "field" then return Editor.type(UI.painted[UI.slots[it.index].stop]) end
	local a = Row.Action(it)
	if a then
		if a.command == "filter" then return UI.setFilter(it.setFilter) end
		if a.command == "map" then return UI.openSubjectMap(it.map, it) end
		if a.command == "refresh" and it.quote == MK.visit then return UI.priceVisit(nav:Top().place, true) end
	end
	-- a link to another tab (the Counter's Sell on this item): that tab, this page beneath it
	if it.dest and it.dest.place.kind == "link" then
		local Comp = Src.Companion()
		if not Comp then return end
		local top = nav:Top().place
		return Comp.Open(it.dest.place.open, it.dest.place.arg, { key = "compendium:" .. top.id, tab = "Compendium", trail = { "Compendium", P.name(top) },
			back = function() if Comp.ShowTab then Comp.ShowTab("Compendium") end draw() end })
	end
	if it.dest then UI.push(it.dest.place) end
end

-- Keep the controller's binding and any armed press. Reload just the
-- callbacks owned by this file.
local host = WC.Kept("HarvestChecklist/BookTab/Cross")
host.row, host.draw = current, draw
function host.active() return not WC.Mouse() and WC.IsFocused(UI.page) end
function host.later() UI:Later() end
function host.open(it)
	local action = Row.Action(it)
	local words = action and action.words or it.kind == "field" and "Search" or it.dest and P.name(it.dest.place)
	if words then return { words = words, fn = function() enter(it) end } end
end
function host.rowOf(ident)
	for _, b in pairs(UI.painted) do if b.entry.ident == ident then return b end end
end
UI.cross = UI.cross or WC.RowCross(UI, host)
-- the d-pad: up and down along the stops (Home's tiles by line), left and right sideways: a tile on
-- the same line, else the List's filter
function UI.move(dx, dy)
	if nav:Top().place.kind == "map" then return Map.mapMove(dx, dy) end
	if nav:Top().place.kind == "chart" then
		local ent = nav:Top()
		if dx ~= 0 then ent.read = math.max(1, (ent.read or 1) + dx) end
		if dy ~= 0 then
			local hs = MK.houses()
			local at = 1
			for i, h in ipairs(hs) do if h == (ent.place.house or MK.house()) then at = i end end
			ent.place.house = hs[(at - 1 + dy) % #hs + 1]
			ent.read = nil
		end
		return UI.drawShown()
	end
	if Rows.move(dx, dy) or dy ~= 0 then return end
	if UI.model and UI.model.chips then return UI.turnChip(dx) end
	if UI.previewChartable then
		UI.previewMap = not UI.previewMap
		UI.drawShown()
	end
end
function UI.turnChip(dx) UI.setFilter(UI.chipBar:Turn(UI.model.chips, UI.model.chip, dx)) end

-- More belongs to the displayed page and the selected record.
function UI.more(it, current)
	local ent = nav:Top()
	local kind = ent.place.kind
	local entries = {}
	local function add(label, run)
		entries[#entries + 1] = { label, function()
			if UI.page:IsVisible() and nav:Top() == ent then run() end
		end }
	end
	local function heat()
		local subject = E.heatKey
		if subject then add("Heat", function()
			local now = E.heatKey
			if now and now.npc == subject.npc and now.map == subject.map then Map.toggleHeat() end
		end) end
	end
	if kind == "map" then
		add("Unwalked", Map.mapUnwalked)
		heat()
		add("Fit map", function() ent.camera = nil; Map.drawMapPlace(ent) end)
	elseif kind == "chart" then
		add("Range", function()
			ent.range = (ent.range or 3) % #Preview.CHART_RANGES + 1
			UI.drawShown()
		end)
	else
		if spellFacet(ent) then
			for _, label in ipairs(C.BookSpellModel.sources) do
				local source = label ~= "Any" and label:lower() or nil
				add("Source · " .. label, function()
					ent.source, ent.cursor, ent.row, UI.vscroll = source, nil, 1, 0
					draw()
				end)
			end
			return entries
		end
		if it and it.e and it.map and it.placed and WC.Aim.Can() then
			local sub = P.subject(it.e, it.map, it.placed, it.service)
			if sub and #GD.places(sub.placed) > 0 then
				add("Guide me", function() GD.start(sub) end)
			end
		end
		local action = Item.tryOn(ent.place)
		if action and not Row.Fight(action) then add(action.label, action.run) end
		local spot = it and (it.map or it.zone)
		if spot and C.Map(spot) then
			add("Show on map", function()
				local r = current()
				if r then UI.openSubjectMap(spot, r) end
			end)
		end
		local map = kind ~= "home" and ent.place.set ~= "spells" and Map.mapOf(ent)
		if map and C.Map(map) then add("Map", function() UI.openSubjectMap(map) end) end
		if it and it.tile and it.slot then
			local slot, curKey = it.slot, it.service
			for _, p in ipairs(FX.PICKS) do
				if p.key ~= curKey then
					local name = p.short or p.name
					local label = p.icon and ("|T%s:16:16:0:0|t %s"):format(p.icon, name) or name
					add(label, function()
						FX.SetHomePick(slot, p.key)
						UI.listDirty = true
						draw()
					end)
				end
			end
		end
		if UI.mini:IsShown() then heat() end
	end
	return entries
end
function UI.padMenu()
	local stop = Rows.padStop()
	local it = UI.items[UI.stops[stop] or 0]
	local ident = Rows.ident(stop)
	return UI.more(it, function()
		local at = Rows.padStop()
		return Rows.ident(at) == ident and UI.items[UI.stops[at] or 0]
	end)
end
function UI.showMore(owner, entries)
	if #entries == 0 then return end
	if WC.InCombat() and WC.ShowMenu then
		return WC.ShowMenu(entries, owner)
	end
	MenuUtil.CreateContextMenu(owner, function(_, menu)
		for _, entry in ipairs(entries) do menu:CreateButton(entry[1], entry[2]) end
	end)
end
-- Guide me: the one aim (WC.Aim) at the thing under the cursor (a tile's: the nearest answer), else
-- the page's thing
local function subjectRow()
	if nav:Top().place.kind == "map" then
		local c = UI.mapChosen
		return c and P.subject(c.e, nav:Top().place.map, c.placed)
	end
	local it = UI.items[UI.stops[WC.Mouse() and UI.sel or Rows.padStop()] or 0]
	if it and it.e and it.map then return P.subject(it.e, it.map, it.placed, it.service) end
	local top = nav:Top().place
	if top.kind == "thing" then return P.subject((P.thingOf(top.key))) end
end

GD.subject = function()
	local place = nav:Top().place
	local ground = place.kind == "map" and UI.mapGround
	return not ground and subjectRow(), ground, place.map
end
-- The search's box: a box of ours over Home's search row (UIParent's, made at load and anchored to
-- the protected window, so the controller's keyboard writes into no box inside a protected frame;
-- Simple Controller: Keyboard names it safe). Cross focuses it, nothing more: the player types with
-- what types into a focused box (the keyboard addon's own key, or the keys). Enter keeps the words,
-- Escape clears them, a click elsewhere or the keyboard addon closing on it keeps them (a focused
-- box keeps the pad's buttons, so it lets go then). Each change of the words searches again
-- (FX.search) and draws Home, the cursor staying on the box; circle then clears them.
Editor.box = Editor.box or S.FieldBox("WowCompanionFindBox")
Editor.box:SetMaxLetters(60)
-- Home owns the global query. List queries belong to their navigation entry.
Editor.HOME = Editor.HOME or { key = "home:find" }
function Editor.HOME.get() return FX.want or FX.query end
function Editor.HOME.set(text) FX.search(text) end
Editor.target = Editor.target or Editor.HOME
function Editor.done(keep)
	if not Editor.typing then return end
	Editor.typing = false
	local text = Editor.box:GetText()
	Editor.box:ClearFocus()
	Editor.box:Hide()
	Editor.target.set(keep and text or "")
	if UI.page and UI.page:IsVisible() then draw() end
end
Editor.box:SetScript("OnTextChanged", function(self)
	if not Editor.typing then return end
	Editor.target.set(self:GetText())
	draw()
end)
Editor.box:SetScript("OnEnterPressed", function() Editor.done(true) end)
Editor.box:SetScript("OnEscapePressed", function() Editor.done(false) end)
WC.KeptHook(UI, "findFocus", Editor.box, "OnEditFocusLost", function() Editor.done(true) end)
-- the box lives while its row does: the row gone from the screen (the window closed, another tab
-- or place, the row repainted as another thing) lets it go, the words kept; asked each frame the
-- box is shown (Buying's stood alone over the world when the window closed, 2026-12-05)
Editor.box:SetScript("OnUpdate", function()
	local b = Editor.boxRow
	if not (b and b:IsVisible() and b.entry and b.entry.key == Editor.target.key) then Editor.done(true) end
end)
if firstLoad then Src.OnKeyboardClosed(function(served) if served == Editor.box then Editor.done(true) end end) end
function Editor.clear()
	local ent = nav:Top()
	if ent.place.kind == "list" then ent.find = "" else FX.search("") end
	if UI.page and UI.page:IsVisible() then draw() end
end
-- cross (a click) on the search row b: the box over it, typing into target (Home's search when none)
function Editor.type(b)
	if InCombatLockdown() or Editor.typing then return end
	local ent = nav:Top()
	Editor.target = ent.place.kind == "list" and { key = b.entry.key, get = function() return ent.find end,
		set = function(text) ent.find = text end } or Editor.HOME
	local w = window()
	local box = Editor.box
	if w then
		box:SetScale(w:GetEffectiveScale() / UIParent:GetEffectiveScale())
		box:SetFrameStrata(w:GetFrameStrata())
		box:SetFrameLevel(w:GetFrameLevel() + 40)
	end
	box:Over(b, b.name, 36)
	Editor.boxRow = b
	Editor.typing = true
	local words = Editor.target.get() or ""
	box:SetText(words)
	box:Show()
	box:SetFocus()
	box:SetCursorPosition(#words)
end
-- Keep the selected location when its map opens, including places without a creature.
function UI.openSubjectMap(map, r)
	if not (map and C.Map(map)) then return end
	local top = nav:Top()
	local place = P.map(top)
	place.map, place.items, place.fromPointer = map, UI.items, WC.Mouse()
	if r and not r.e then
		place.subject = { map = map, travel = r.travel, name = r.name, cols = r.cols, atlas = r.atlas, key = r.key, placed = r.placed }
	else
		local e = r and r.e or top.place.kind == "thing" and P.thingOf(top.place.key)
		place.subject = P.subject(e, map, r and r.placed, r and r.service)
	end
	UI.push(place)
end

function UI:VerbMenu(it, b)
	if not it then return end
	local ent = nav:Top()
	if b.stop ~= UI.sel and it.kind == "thing" then Rows.choose(b.stop) end
	local ident, map, id = Rows.ident(b.stop), it.map or it.zone, it.e and keyOf(it.e)
	local function current()
		local r = b.entry
		if UI.page:IsVisible() and WC.Mouse() and nav:Top() == ent and b:IsVisible() and r and Rows.ident(b.stop) == ident
			and (r.map or r.zone) == map and (r.e and keyOf(r.e)) == id then return r end
	end
	UI.showMore(b, UI.more(it, current))
end

local function buildSearch()
	-- Clear glyph inside the active search field.
	local clear = CreateFrame("Button", nil, UI.content)
	clear:SetSize(22, 22)
	local art = clear:CreateTexture(nil, "ARTWORK")
	art:SetSize(16, 16)
	art:SetPoint("CENTER")
	art:SetAtlas("common-search-clearbutton")
	art:SetAlpha(0.82)
	clear:SetScript("OnEnter", function(self) art:SetAlpha(1); GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); GameTooltip:SetText("Clear search"); GameTooltip:Show() end)
	clear:SetScript("OnLeave", function(self) art:SetAlpha(0.82); if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	clear:SetScript("OnMouseDown", function() art:SetAlpha(0.55) end)
	clear:SetScript("OnMouseUp", function(self) art:SetAlpha(self:IsMouseOver() and 1 or 0.82) end)
	WC.MarkIgnored(clear)
	clear:Hide()
	UI.clearFind = clear
	UI.clearFind:SetScript("OnClick", function()
		if Editor.typing then Editor.box:SetText("") else Editor.clear() end
	end)
end
function UI.attachSearch()
	local field
	if WC.Mouse() then
		for _, b in pairs(UI.painted) do
			if b.entry.kind == "field" and b.entry.asked then field = b break end
		end
	end
	local x=UI.clearFind
	local old=x:GetParent()
	if old.field and old~=field then old.field:SetLens(true) end
	if field then field.field:SetLens(false) end
	if field then
		if old~=field then x:SetParent(field); x:ClearAllPoints(); x:SetPoint("RIGHT",-4,0) end
		x:Show()
	else x:Hide() end
end

-- Measure the combinations available on the whole page. Spell catalogue
-- rows are doors and never expose a selection.
local function dockRows(width)
	local p = nav:Top().place
	if not UI.model or p.set == "spells" then return 0 end
	local guide = p.kind == "thing" and P.thingOf(p.key)
	local n = guide and 1 or 0
	local seen = {}
	for _, it in ipairs(UI.model.items) do
		local open = Row.Kind(it, p.id) == "thing" and it.dest
		if open or it.kind == "thing" then
			local map = it.map or it.zone
			local canGuide = guide or it.e and it.map
			local k = (open and 1 or 0) + (map and 2 or 0) + (canGuide and 4 or 0)
			if not seen[k] then
				seen[k] = true
				local verbs = {}
				if open then verbs[1] = { label = "Open" } end
				if canGuide then verbs[#verbs + 1] = { label = "Stop guiding" } end
				if map then verbs[#verbs + 1] = { label = "Show on map" } end
				n = math.max(n, UI.dock:Rows(verbs, width))
				if n == 2 then break end
			end
		end
	end
	return n
end
function UI.lay()
	local W, H = UI.shift:GetWidth(), UI.shift:GetHeight()
	if W <= 0 or H <= 0 then return end
	local kind = nav:Top().place.kind
	local full = kind == "map" or kind == "chart"
	local left = kind == "home" and Rows.homeSplit(W) or split(W)
	local gap = S.SEAM + 2 * WELL_PAD
	-- A preview needs at least the width of a Home tile to show a picture.
	if W - left - gap < Rows.tileMin then left = W end
	local beside = left < W
	UI.homeRoom = beside
	local x = full and 0 or beside and left + S.SEAM or 0
	local paneW = math.max(1, W - x - 2 * WELL_PAD)
	UI.dockWidth = paneW
	local reserve = UI.dock:Reserve(WC.Mouse() and not full and dockRows(paneW) or 0)
	UI.dark:ClearAllPoints()
	UI.dark:SetPoint("TOPLEFT")
	UI.dark:SetPoint("BOTTOMRIGHT", UI.shift, "BOTTOMLEFT", left, 0)
	UI.scroll:ClearAllPoints()
	UI.scroll:SetPoint("TOPLEFT", WELL_PAD, -WELL_PAD)
	UI.scroll:SetPoint("BOTTOMRIGHT", UI.shift, "BOTTOMLEFT", left - WELL_PAD, WELL_PAD + (beside and 0 or reserve))
	UI.content:SetWidth(math.max(1, left - 2 * WELL_PAD))
	UI.light:SetShown(beside or full)
	UI.light:ClearAllPoints()
	UI.light:SetPoint("TOPLEFT", x, 0)
	UI.light:SetPoint("BOTTOMRIGHT")
	UI.preview:SetShown(beside or full)
	UI.preview:ClearAllPoints()
	UI.preview:SetPoint("TOPLEFT", x + WELL_PAD, -WELL_PAD)
	UI.preview:SetPoint("BOTTOMRIGHT", -WELL_PAD, WELL_PAD + reserve)
	local dock = UI.dock.frame
	dock:ClearAllPoints()
	dock:SetPoint("BOTTOMLEFT", UI.shift, "BOTTOMLEFT", x + WELL_PAD, WELL_PAD)
	dock:SetPoint("BOTTOMRIGHT", UI.shift, "BOTTOMRIGHT", -WELL_PAD, WELL_PAD)
	Preview.layout(kind, paneW, H - 2 * WELL_PAD - reserve)
end

local function build(p)
	UI.page = p
	S.PageRock(p)
	UI.header = WC.PageHeader(p.host.head, {
		owner = UI, inset = S.HEAD_PAD, edge = S.HEAD_END,
		indicators = function() if UI.model then header(nav:Top()) end end,
		back = function() UI.pop() end,
		pick = function(c)
			if c.back then UI.handBack() elseif c.at then UI.popTo(c.at) elseif c.place then UI.push(c.place, true) end
		end,
	})
	UI.chipBar = S.Chips(p)
	UI.chipBar:SetPoint("TOPLEFT", WELL_PAD, -WELL_PAD)
	UI.chipBar:SetPoint("TOPRIGHT", -WELL_PAD, -WELL_PAD)
	UI.body = CreateFrame("Frame", nil, p)
	UI.body:SetPoint("TOPLEFT")
	UI.body:SetPoint("BOTTOMRIGHT")
	-- the slide moves this, inside the body
	UI.shift = CreateFrame("Frame", nil, UI.body)
	UI.shift:SetPoint("TOPLEFT")
	UI.shift:SetPoint("BOTTOMRIGHT")
	UI.dark = S.Well(UI.shift, "you", S.DEEPER)
	UI.light = S.Well(UI.shift, "claude")
	Rows.build(UI.shift)
	Preview.build(UI)
	Preview.bind(UI, nav)
	UI.dock = WC.VerbDock(UI.shift, UI, { wrap = true })
	buildSearch()
	-- Hosted in the Companion window: yield focus stop to the shared protected combat stop so
	-- SmartNavigation never sits on a hidden page across combat tab switches.
	UI.stop = p.host and p.host.stop or UI.shift
	if p.host and p.host.stop then
		WC.MarkIgnored(UI.shift)
	else
		WC.MarkFocusable(UI.shift)
		WC.HoldCursor(UI.shift)
	end
end

-- the game sent a name the page asked for, or the quest log changed: the page again, soon
do
	function UI.soon()
		if not (UI.page and UI.page:IsVisible()) or UI.soonWaiting then return end
		UI.soonWaiting = true
		C_Timer.After(0.2, function()
			UI.soonWaiting = false
			UI.listDirty = true
			draw()
		end)
	end
	WC.KeptEvents("HarvestChecklist/SpellData", "SPELL_DATA_LOAD_RESULT", function(_, _, id, ok)
		id = R.Arrived("spell", id, ok)
		if id and UI.page and UI.page:IsVisible() and (UI.previewSpell == id or nav:Top().place.key == "spell:" .. id) then UI.soon() end
	end)
	WC.KeptEvents("HarvestChecklist/QuestLog", "QUEST_LOG_UPDATE", function()
		if not (UI.page and UI.page:IsVisible()) then return end
		if nav:Top().place.set == "spells" then return end
		for _, it in ipairs(UI.items) do
			if (it.e and B.QuestsAt(it.e)) or (it.key and it.key:find("^quest:")) then return UI.soon() end
		end
		if nav:Top().place.kind == "thing" then UI.soon() end
	end)
end
C.SpellRecent.OnDirty(function(id)
	FX.indexSpell(id)
	if not (UI.page and UI.page:IsVisible()) then return end
	local place = nav:Top().place
	local key = place.key or ""
	if place.kind == "home" or place.set == "spells" or key:match("^npc:") or key:match("^spell:") then
		UI.listDirty = true
	end
end)
function UI.aimChanged() if UI.page and UI.page:IsVisible() then UI.listDirty = true end end
if firstLoad then WC.Aim.OnChange(function() UI.aimChanged() end) end

-- the tests open a place as a step does: Home, then the List of a door or a filter
C.BookModes = {}
C.BookModes[1] = { set = "nearby", filter = "all" }
for _, k in ipairs(B.KINDS) do C.BookModes[#C.BookModes + 1] = { set = "nearby", filter = k.key } end
for _, set in ipairs({ "todo", "recording" }) do
	C.BookModes[#C.BookModes+1] = { set = set, filter = "all" }
	for _, t in ipairs(B.TASKS[set]) do C.BookModes[#C.BookModes+1] = { set = set, filter = t.key } end
end
C.BookModes[#C.BookModes+1] = { set = "zones" }
C.BookModes[#C.BookModes + 1] = { set = "market", filter = "all" }
C.BookModes[#C.BookModes + 1] = { set = "market", filter = "gone" }
C.BookModes[#C.BookModes + 1] = { set = "market", filter = "every" }
C.BookModes[#C.BookModes + 1] = { set = "haul", filter = "all" }
C.BookModes[#C.BookModes + 1] = { set = "haul", filter = "ever" }
C.BookModes[#C.BookModes + 1] = { home = true }
-- A link enters a drawable place. Back at that boundary returns to its caller.
function C.OpenPlace(from, place)
	nav:Reset()
	if place then browse(place) end
	nav:Link(from)
	UI.restoreScroll = 0
	local Comp = Src.Companion()
	if Comp and Comp.ShowTab then Comp.ShowTab("Compendium") end
	draw()
end
function C.OpenFrom(from, key)
	C.OpenPlace(from, P.thing(key))
end
do
	local Comp = Src.Companion()
	if Comp and Comp.Opens then
		Comp.Opens("thing", function(key, from) C.OpenFrom(from, key) end)
		Comp.Opens("compendium", function(place, from) C.OpenPlace(from, place) end)
		Comp.Opens("chart", function(arg, from)
			local id, house = arg, nil
			if type(arg) == "table" then id, house = arg.item or arg.id, arg.house end
			if tonumber(id) then C.OpenPlace(from, P.chart(tonumber(id), house)) end
		end)
	end
end
function C.BookMode(i)
	local m = C.BookModes[i]
	nav:Reset()
	if not m.home then
		local names = { nearby = "Nearby", todo = "To do", zones = "Zones", haul = "Haul", market = "Market" }
		nav:Push(P.list(m.set, nil, names[m.set]))
		nav:Top().filter = m.filter
		nav:Top().order = nil
	end
	UI.restoreScroll = 0
	draw()
end
-- the place shown: a List's set ("nearby" ...), "thing", "home"
function C.BookSet()
	local p = nav:Top().place
	return p.set or p.kind
end
function C.BookHolds(e) return B.Holds(e, nav:Top().filter or "all") end
function C.BookTodoFilter() return nav:Top().filter or "all" end
C.BookLevel = function() return nav:Depth() - 1 end

local wrap = WC.Perf.Wrap
UI.retext = wrap("Compendium retext", UI.retext)
UI.wordsMoved = wrap("Compendium words moved", UI.wordsMoved)

function UI.bindPage(p)
	UI.header.back:SetScript("OnEnter", function(self)
		local name = nav:BackName(P.name)
		if not name then return end
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText(name)
		GameTooltip:Show()
	end)
	UI.header.back:SetScript("OnLeave", function() GameTooltip:Hide() end)
	UI.scroll:SetScript("OnMouseWheel", function(_, delta)
		Rows.setScroll(UI.vscroll - delta * (S.SIZE.row + 2 * WELL_PAD))
	end)
	UI.shift:SetScript("OnSizeChanged", function()
		UI.lay()
		UI.listDirty = true
	end)
	local hadPad = p.pad ~= nil
	p.pad = {
		move = function(dx, dy) UI.move(dx, dy) end,
		menu = UI.padMenu,
		crossDown = UI.cross.Down, crossUp = UI.cross.Up, cancelHold = UI.cross.Cancel,
		square = GD.toggle,
		squareLabel = function()
			if not WC.Mouse() then return GD.label() end
		end,
		first = function() return UI.stop end,
		-- the legend's words (the controller's): cross names the row it goes into (or its action), circle
		-- the place behind, the chips' Kind too
		prompts = function()
			local out = {}
			if WC.Mouse() then return out end
			out[1] = UI.cross.Prompt(current())
			if nav:Top().place.kind == "map" then
				out[#out + 1] = { "PAD2", nav:BackName(P.name) }
				return out
			end
			if nav:Top().place.kind == "chart" then
				out[#out + 1] = { "PAD2", nav:BackName(P.name) }
				out[#out+1] = { "DIRPADHORIZONTAL", "Time" }
				out[#out+1] = { "DIRPADVERTICAL", nav:Top().place.house or MK.house() or "House" }
				return out
			end
			local clears = UI.model and UI.model.clear
			local backWord = (clears and "Clear") or nav:BackName(P.name) or (FX.asked() and "Clear")
			if backWord then out[#out + 1] = { "PAD2", backWord }
			elseif not WC.InCombat() then out[#out + 1] = { "PAD2", "Close" } end
			if UI.model and UI.model.chips then out[#out + 1] = { "DIRPADHORIZONTAL", "Kind" }
			elseif UI.previewChartable then out[#out + 1] = { "DIRPADHORIZONTAL", UI.previewMap and "Prices" or "Map" } end
			return out
		end,
	}
	-- circle pops while there is a place under the top; at Home it clears the words asked, else it is
	-- the window's own
	local function setCircle() p.pad.circle = (UI.model and UI.model.clear and Editor.clear) or ((nav:Depth() > 1 or nav:ReturnTo()) and UI.pop) or (FX.asked() and Editor.clear) or nil end
	if hadPad then setCircle() end
	UI.since = UI.since or 0
	Store.watch(function() return nav:Top() end, function() return p:IsVisible() end, function()
		Map.refreshLive()
		if UI.waiting and not Store.spent() then Rows.reserve() end
		Map.fogMore()
	end)
	p:SetScript("OnUpdate", WC.Perf.Wrap("Compendium tick", function(_, elapsed)
		-- its work queued in the background while it is shown (a job's error drops it from the queue)
		Store.wake()
		setCircle()
		E.follow()
		Map.drawArrow()
		-- (after the redraw a job's end brought, which asks the job after it: never a frame with none)
		Map.drawWorking()
		UI.since = UI.since + elapsed
		local settled = UI.arriving and not UI.model.loading and not Store.finding()
		if settled or UI.listDirty then UI.since = 0.5 end
		if UI.since < 0.5 then return end
		UI.since = 0
		-- Results publish atomically. A pending query changes only the
		-- progress indicator until the next result replaces the old one.
		local place = nav:Top().place
		if UI.waiting and not UI.listDirty and not next(touched) then
			local words, d, t, said = L.W.state()
			if words then progress(words,d,t,said) return end
		elseif not UI.waiting then progress() end
		Preview.updateMapGuide()

		local map, x, y = player()
		local moved = x and (x ~= UI.drawnX or y ~= UI.drawnY) and UI.wordsMoved(map, x, y)
		if UI.listDirty or map ~= UI.drawnMap or settled or p:GetWidth() ~= UI.drawnW or p:GetHeight() ~= UI.drawnH then
			UI.solved = false
			draw()
			return
		end
		-- places solved and records of things shown, while the things listed stayed: their rows made
		-- again in place (the whole page only when they cannot be)
		if UI.solved or next(touched) then
			UI.solved = false
			if not UI.patch(touched) then return draw() end
			wipe(touched)
		end
		if moved then UI.retext(map, x, y) end
	end))
	WC.KeptHook(UI, "pageHide", p, "OnHide", function()
		UI.cross.Cancel()
		Store.focus(nil)
		Store.follow("lookahead",1,{})
		for _,name in ipairs({"map","page","rows","item","spells","zone"}) do Store.asking(name,nil) end
		Store.during,L.W.place = nil,nil
		if not p:IsShown() and p.host and p.host.clearAnchor then p.host.clearAnchor() end
		MK.visit, UI.deferredQuote = nil, nil
		UI.hoverAt = nil
		Rows.rowTip(nil)
		L.W.reset()
		Editor.done(true)
		Store.wake()
	end)
	WC.KeptHook(UI, "pageShow", p, "OnShow", function()
		if p.host and p.host.setAnchor then p.host.setAnchor(10, UI.painted[UI.sel] or UI.shift) end
		C.Read()
		-- a place that depends on where the player stands is sorted again as it is looked at anew
		nav:Top().reorder = true
		UI.lay()
		UI.listDirty = true
		draw()
		setCircle()
	end)
	-- what the Market's reads, the trades and the bags say changes while the page is open (a scan, a
	-- purchase, a post, an auction up or gone, what is carried): a Market list's rows and an item's
	-- page say it, so the page again at the next tick
	local function again() if p:IsVisible() then UI.listDirty = true end end
	UI.bus = UI.bus or WC.Module("Compendium")
	local bus = UI.bus
	bus:On("INPUT_MODE", function() if p:IsVisible() then MP.stop(UI.mini); draw() end end)
	bus:On("ITEM_ARRIVED", function(ids)
		if not p:IsVisible() then return end
		local key = nav:Top().place.key
		local id = type(key) == "string" and tonumber(key:match("^item:(%d+)$"))
		if ids[id] or UI.recordTip and ids[UI.recordTip.item] then UI.soon() end
	end)
	bus:On("COMBAT_CHANGED", function(inCombat)
		if inCombat then Editor.done(true) end
		if p:IsVisible() then
			UI.listDirty = true
			draw()
		end
	end)
	bus:On("MARKET_SCAN", function()
		MK.home = nil
		again()
	end)
	bus:On("AH_BOUGHT", again)
	bus:On("AUCTION_POSTED", again)
	UI.changes = UI.changes or CreateFrame("Frame")
	local changes = UI.changes
	changes:RegisterEvent("AUCTION_HOUSE_SHOW")
	changes:RegisterEvent("AUCTION_HOUSE_CLOSED")
	changes:RegisterEvent("BAG_UPDATE_DELAYED")
	changes:RegisterEvent("PLAYER_TARGET_CHANGED")
	changes:RegisterEvent("QUEST_LOG_UPDATE")
	changes:RegisterEvent("OWNED_AUCTIONS_UPDATED")
	changes:SetScript("OnEvent", function(_, event)
		if event == "AUCTION_HOUSE_CLOSED" then MK.visit = nil end
		again()
	end)
end

function UI.mount(p)
	build(p)
	UI.bindPage(p)
end
if firstLoad then
	Src.Companion().AddTab("Compendium", function(p) UI.mount(p) end, { combat = true })
elseif UI.page then
	UI.bindPage(UI.page)
end
