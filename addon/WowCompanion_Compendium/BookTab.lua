-- Compendium owns the stack, input and incremental updates. BookList lays out
-- the visible rows. BookPreview paints the picture and the facts below it.
-- One place fills the page at a time, and the places are a stack (Nav.lua): Home at the bottom;
-- cross on a row pushes the place it names, circle pops one; nothing else changes depth.
-- The page holds one Blizzard cursor stop. Up and down walk its rows. Left and right
-- walk tiles, change a row's amount or a filter, or switch the preview. Cross acts or enters, circle goes
-- back, square guides and triangle opens More.
-- With the mouse a door, a tile or a command is lit while the pointer is on it, the preview
-- showing it, and one click goes in or acts; it is never selected. A record selects on one
-- click, stays lit and opens on two. Its preview offers Open, its own press, Guide me and Show
-- on map where available. Right-click opens More. A record under the pointer shows its tooltip and leaves the
-- selection in place.
-- Keep the visible order while coverage grows. Distances tick in place.
local Compendium = WowCompanionCompendium
local C = HarvestChecklist
if not (WC.Window and WC.Window.AddTab) then return end

local B, R, Src, Layers = C.Book, C.Game, C.Sources, C.BookLayers
local S = WC.Style
local Fmt, Store, FX, MK = C.BookFormat, C.BookStore, C.BookIndex, C.BookMarket
local P, Item, List, Recipe = C.BookPlaces, C.BookItemModel, C.BookListModel, C.BookRecipeModel
local Map, GD = Compendium.BookMap, Compendium.BookGuide
local Rows, Preview, Row = Compendium.BookList, Compendium.BookPreview, WC.Row
local nav = Compendium.BookNav or WC.Nav.New(P.home())
Compendium.BookNav = nav
local UI = WC.Kept("WowCompanionCompendium/BookTab")
Compendium.BookUI = UI
local function activeReader() return UI.reader end
function Compendium.BookReader() return UI.reader end
local firstLoad = UI.mount == nil
if firstLoad then
	UI.touched, UI.editor = {}, {}
	UI.name = "Compendium"
	WC.RowOwner(UI.name, UI)
end
local Editor, touched = UI.editor, UI.touched
local keyOf, player = Fmt.keyOf, Fmt.player
local WELL_PAD = S.PANEL_PAD
local function window() return WC.Window and WC.Window.Get and WC.Window.Get() end

-- the rows column's width at the page's width (the design, section 6: one rule at every size)
local function split(w) return math.floor(math.max(240, math.min(340, w * 0.55))) end
-- A changed membership needs the whole list. A changed value only needs its row.
local REACHED = { dialog = true, vendor = true, trainer = true, offer = true, handin = true, kill = true, loot = true }
local PAINT = "Compendium paint"
local paint
local revision = 0
local function cancelPaint()
	if Store.pending(PAINT) then Store.asking(PAINT,nil) end
	UI.listDirty = nil
end
local function dirty(previewOnly)
	if not (UI.page and UI.page:IsVisible()) then return end
	if not previewOnly then UI.listDirty = true end
	revision = revision + 1
	if not Store.pending(PAINT) then
		local job = Store.want(PAINT,PAINT,0,paint)
		job.reader, job.onError = UI.reader, cancelPaint
	end
end
local function changed(kind, key, e, record, at)
	local place = nav:Top().place
	if kind=="list" and key and place.kind=="home" and FX.asked() and not FX.hits[key] then return end
	if kind == "geometry" then
		dirty(true)
	elseif kind == "item" then
		Rows.invalidateItem(key)
		local wanted = Fmt.clearAsked("items", key) or (UI.wants and UI.wants.items[key])
		if wanted or Preview.hasRecordTip(key) then
			if UI.wants then UI.wants.items[key] = nil end
			dirty()
		end
	elseif kind == "quest" then
		local wanted = Fmt.clearAsked("quests", key) or not key or (UI.wants and UI.wants.quests[key])
		if wanted then
			if UI.wants and key then UI.wants.quests[key] = nil end
			dirty()
		end
	elseif kind == "npc" then
		if UI.wants and next(UI.wants.npcs) then dirty() end
	elseif kind == "map" then
		if place.set == "zone" and place.arg == key then dirty() end
	elseif kind == "evidence" then
		local sub = Map.subject()
		if sub and sub.e and (not key or sub.e.npc==key) and sub.map==e and UI.page and UI.page:IsVisible() then
			if Layers.usesFused(sub) then Map.markRefresh()
			elseif key then touched[keyOf(sub.e)] = true
			else dirty(true) end
		end
	elseif kind == "rerank" then
		if place.kind == "home" then nav:Top().order = nil end
	elseif kind == "record" then
		if e then
			if place.set=="haul" or place.set=="haulhere" then dirty()
			elseif place.kind=="thing" then
				if place.key==key then dirty() end
			elseif place.set~="zones" and (place.kind~="home" or FX.hits[key]) then
				touched[key] = true
			end
		end
		if REACHED[record] then GD.reached(key, at) end
	elseif kind == "place" then
		if not FX.asked() or place.kind ~= "home" or FX.hits[key] then
			touched[key] = true
		end
	else
		dirty()
	end
end
-- a place's name on the trail: an item's in its quality's colour
local function trailName(place, fast)
	local name = place.name
	if not name then
		if fast and place.kind == "thing" then
			local side, id = place.key:match("^(%a+):(%d+)$")
			id = tonumber(id)
			local recipes = Src.Professions().Recipes
			name = side == "npc" and (C.NpcLabel(id) or ("Creature " .. id))
				or side == "item" and (R.ItemName(id) or C.Claims.ItemName(id) or "An item")
				or side == "recipe" and recipes and recipes[id] and recipes[id][1]
				or side == "quest" and (R.QuestTitle(id) or "A quest")
				or P.name(place)
		else
			name = P.name(place)
		end
	end
	local item = place.kind == "thing" and tonumber(place.key:match("^item:(%d+)$"))
	local colour = item and ITEM_QUALITY_COLORS[R.ItemQuality(item) or -1]
	return colour and (colour.hex .. name .. "|r") or name
end

function UI:Top() return nav:Top() end
function UI:Hover(b, on)
	if on or Rows.hoverAt() == b.stop then Rows.hover(on and b.stop or nil) end
end

-- Header actions belong to the place. Hover changes only the content below.
local function spellFacet(ent)
	return ent.place.set == "spells" and ent.filter ~= "recent"
end
local function header(ent)
	local place, model = ent.place, UI.model
	local kind, verbs = place.kind, {}
	local pendingModel = model and model.pendingModel
	if WC.Mouse() and kind ~= "map" and kind ~= "chart" then
		if spellFacet(ent) then
			verbs[#verbs+1] = { label = "Source · " .. (ent.source or "Any"), run = function() UI.showMore(UI.page.host.head, UI.more()) end }
		end
		local map = not pendingModel and Map.mapOf(ent) or nil
		local e, side
		if kind == "thing" then
			if pendingModel then side = place.key:match("^(%a+):") else e, side = P.thingOf(place.key) end
		end
		if kind == "home" or place.set == "nearby" or place.set == "zone" or side == "npc" or side == "object" then
			verbs[#verbs + 1] = { label = "Map", token = map, disabled = not (map and C.Map(map)),
				run = function() UI.openSubjectMap(map) end }
		end
		local hk = Map.heatKey()
		if side == "npc" and e and hk and hk.npc == e.npc then
			local heat = Map.isHeat()
			verbs[#verbs + 1] = { label = heat and "Hide heat" or "Show heat", also = heat and "Show heat" or "Hide heat",
				disabled = not (hk and e and hk.npc == e.npc), run = Map.toggleHeat }
		end
		if side == "item" and Src.Market() then
			local mapView = Preview.isMapView()
			verbs[#verbs + 1] = { label = mapView and "Prices" or "Map view", also = mapView and "Map view" or "Prices",
				disabled = not Preview.isChartable(), run = Preview.toggleMapView }
		end
		verbs[#verbs + 1] = Item.tryOn(place)
	end
	local count = kind == "list" and (model.right or model.count)
	local back = WC.Nav.BackLeaves(nav) and trailName(nav:Under().place) or nil
	-- A pending list has no final count, even before the bar appears.
	local barred = UI.waiting or UI.wait and UI.wait:Shown()
	local function labelOf(pl) return trailName(pl, pendingModel and pl == place) end
	UI.header:Draw(WC.Nav.Crumbs(nav, labelOf), not barred and count and (type(count) == "number" and S.Count(count) or count) or "",
		nil, true, verbs, back)
end

local function open(it) UI.push(it.dest.place) end
-- what a thing's row offers the mouse: its page, its amount one either way (before the press, whose
-- words change width with it), and its press, greyed with why when it cannot act
local function rowVerbs(it)
	local verbs = {}
	if it.dest then verbs[1] = { label = "Open", token = it.dest.place.id, run = function() open(it) end } end
	if it.step then
		verbs[#verbs + 1] = { label = "Fewer", token = it.ident, run = function() it.step(-1) end }
		verbs[#verbs + 1] = { label = "More", token = it.ident, run = function() it.step(1) end }
	end
	if it.action then
		local act = WC.RowAction(it, it.action)
		if act.disabled and not it.action.wait then act.label = act.disabled end
		verbs[#verbs + 1] = act
	end
	return verbs
end
-- The preview's Guide stays in the dock, whether its subject is a page or a row.
local function dock(ent)
	local over = Rows.overStop()
	local it = not over and Rows.selectedItem() or nil
	local ident = it and it.ident or ent.place.id
	local verbs = it and it.kind == "thing" and rowVerbs(it) or {}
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

function UI.drawShown(deferHeader, facts)
	local ent = nav:Top()
	local kind = ent.place.kind
	if UI.wants then Fmt.setWants(UI.wants) end
	if kind == "map" then Map.drawMapPlace(ent) else Rows.focus(); Preview.draw(facts) end
	if WC.Mouse() and kind ~= "map" and kind ~= "chart" then dock(ent) else UI.dock.frame:Hide() end
	if not deferHeader then
		header(ent)
		if not WC.Mouse() then WC.Send("LEGEND_REFRESH") end
	end
end

-- The rows of the things in keys made again in place (a record or a place of each since the page
-- was drawn): each row its words, icon and mark anew, the held order kept; the preview again when
-- the cursor's thing is among them; on the Map its pins. false when the place shown cannot be made
-- so (a thing's rows came or went, or the place is drawn only whole): the caller draws the page. A
-- placeholder still waiting on its model has no rows to patch: the model's arrival draws the page.
function UI.patch(keys)
	if not next(keys) or UI.model and UI.model.pendingModel then return true end
	local ent = nav:Top()
	local place = ent.place
	if place.kind == "chart" or place.set == "spells" then return true end
	if place.kind == "map" then
		for _, it in ipairs(Map.stops() or {}) do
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
	for i, it in ipairs(Rows.items()) do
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
		local rows = e and Store.read(UI.reader,List.rowsOf,ent,e)
		if rows == nil and e then return false end
		-- the rows it has shown and those it has now: the same keys, else the list is made again
		for k in pairs(byEntry[key] or {}) do if not (rows and rows[k]) then return false end end
		for k in pairs(rows or {}) do if not byKey[k] then return false end end
		for k, new in pairs(rows or {}) do
			for _, i in ipairs(byKey[k]) do
				local changedH, hasSlot = Rows.replace(i, new)
				if changedH then relay = true end
				if hasSlot then repaint = true end
			end
		end
	end
	if relay then Rows.layRows() elseif repaint then Rows.paint() end
	if repaint then UI.drawShown() end
	return true
end

local function recipeOf(place)
	return place.kind == "thing" and tonumber(place.key:match("^recipe:(%d+)$")) or nil
end
-- A refresh retires the previous quote, including when the house never answers.
function UI.priceVisit(place, refresh)
	if WC.InCombat() then
		MK.clearVisit(not refresh and place or nil)
		UI.deferredQuote = place
		return
	end
	UI.deferredQuote = nil
	local spell = recipeOf(place)
	MK.priceVisit(place, refresh, spell and Recipe.missing(spell))
end
WC.KeptEvents("WowCompanionCompendium/Price", "PLAYER_REGEN_ENABLED", function()
	if UI.page and UI.page:IsVisible() and UI.deferredQuote == nav:Top().place then UI.priceVisit(UI.deferredQuote, true) end
end)

local function updateWait(ent, drawn)
	local words, d, t, _, stage, stages, measured = UI.reader.state()
	local fg = words ~= nil
	-- A checkpoint save can outlive foreground work; show it in the bar without holding UI.waiting.
	if not words then
		local _, _, write = C.ReadProgress()
		if write and not write.ended and not write.error and (write.total or 0) > 0 then
			words, d, t, stage, stages, measured = "Saving journal checkpoint", write.done or 0, write.total, 1, 1, true
		end
	end
	if UI.wait then
		if not words and drawn and UI.model and UI.model.failed then UI.wait:Cancel()
		else UI.wait:Update(ent, words and d or nil, measured and t or 0, words, stage, stages, drawn, measured) end
	end
	UI.waiting = fg or Rows.pending()
	UI.reader.log(fg)
	return fg, words ~= nil
end
UI.draws = UI.draws or 0
local function modelFor(ent, pace)
	-- Only consume updates that preceded this read. More can arrive while it yields.
	wipe(touched)
	UI.drawnMap, UI.drawnX, UI.drawnY = player()
	if UI.reader.place~=ent then
		Store.asking("map",nil)
		Store.visit(ent.place)
	end
	UI.priceVisit(ent.place)
	if ent.place.kind == "home" and ent.reorder and ent.order and ent.query == FX.query then FX.rerank() end
	local links
	local id = ent.place.kind == "thing" and tonumber(ent.place.key:match("^item:(%d+)$"))
	if id then
		local Pages = Src.Pages()
		local canOpen = Pages and Pages.CanOpen
		links = { quote = MK.currentVisit(), buy = canOpen and canOpen("buy", id), sell = canOpen and canOpen("selling", id) }
	elseif recipeOf(ent.place) then links = { quote = MK.currentVisit() } end
	return List.prepare(ent,links,UI.reader,pace)
end

local function publish(ent, model, items, stop, facts)
	UI.draws = UI.draws + 1
	UI.listDirty = nil
	UI.since = 0
	UI.wants = model.wants or { items = {}, spells = {}, quests = {}, npcs = {} }
	Fmt.setWants(UI.wants)
	local queryChanged = ent.place.kind == "home" and model.query ~= ent.query
	if model.after ~= ent.after then
		stop, facts = nil, nil
		ent.after, ent.row = model.after, 1
		ent.cursor = not WC.Mouse() and model.query == ent.query and model.first or nil
		Rows.resetScroll(0)
	end
	if ent.place.kind == "home" and FX.asked(UI.reader.search) and model.first and not Editor.typing
		and not WC.Mouse() and (queryChanged or not ent.cursor or ent.cursor == "home:find") then
		stop, facts = nil, nil
		ent.cursor, ent.row = nil, 2
	end
	ent.order, ent.query, ent.reorder = model.order, model.query, nil
	ent.place.items = nil
	UI.model = model
	UI.chipBar:SetShown(model.chips ~= nil)
	if model.chips then UI.chipBar:Set(model.chips, model.chip, UI.setFilter) end
	-- the body under the chips, Style.PANEL_PAD under them as they are under the page's top
	UI.body:ClearAllPoints()
	UI.body:SetPoint("TOPLEFT", 0, -(model.chips and UI.chipBar:GetHeight() + 2 * WELL_PAD or 0))
	UI.body:SetPoint("BOTTOMRIGHT")
	local onMap = ent.place.kind == "map"
	local onChart = ent.place.kind == "chart"
	local mode = onMap and "map" or onChart and "chart" or ent.place.kind == "home" and "home" or "list"
	local bw, bh = UI.body:GetWidth(), UI.body:GetHeight()
	local sizeChanged = bw > 0 and bh > 0 and (UI.laidW ~= bw or UI.laidH ~= bh)
	if sizeChanged then UI.shift:SetSize(bw, bh) end
	if sizeChanged or UI.wasMode ~= mode or UI.wasMouse ~= WC.Mouse() or UI.dockItems ~= model.items then
		UI.dockItems = model.items
		UI.wasMouse = WC.Mouse()
		UI.wasMode = mode
		UI.lay()
	end
	if not onMap then
		Preview.hideMapChrome()
		Map.stopPointer()
		Map.clearFog()
	end
	Rows.setShown(not (onMap or onChart))
	UI.dark:SetShown(not (onMap or onChart))
	if onMap or onChart then
		Rows.clear(model.items)
		Preview.clear()
	else
		Rows.show(model.items, ent, items, stop)
	end
	-- Update wait after preview/map layers are enqueued so initial map work joins the same bar.
	UI.drawShown(true, facts)
	updateWait(ent, true)
	header(ent)
	local turn = UI.turn
	if turn and (turn.entry ~= ent or not model.placeholder) then
		UI.turn = nil
		if turn.entry == ent then
			UI.swap:Nudge(UI.shift, turn.dir)
			UI.motion:Flush()
		end
	end
	if not WC.Mouse() then WC.Send("LEGEND_REFRESH") end
	if WC.StartupMark and not UI.waiting and not model.waiting then WC.StartupMark("Shown page settled", ent.place.id) end
end

-- The same deadline covers inline model reads, row layout and preview facts.
paint = function()
	local ent = nav:Top()
	local version, cursor, row = revision, ent.cursor, ent.row
	local full, model = UI.listDirty, UI.model
	local since = Fmt.arrivalSeq()
	if full then
		C.Checkpoint.Slice(Store.pace)
		model = modelFor(ent)
		C.Checkpoint.Slice(nil)
		Fmt.setWants(model.wants)
	end
	local items, it, stop, hasStops, facts
	Store.pace()
	if ent.place.kind ~= "map" and ent.place.kind ~= "chart" then
		if full then
			items,it,stop,hasStops = Rows.prepare(model.items,ent,UI.reader,Store.pace)
			Store.pace()
		else
			items,it,hasStops = Rows.items(),Rows.shownItem(),#Rows.stops()>0
		end
		facts = Preview.prepare(ent,model,items,it,hasStops,Store.pace)
		Store.pace()
	end
	local awaited = UI.reader.awaited
	return function()
		if version ~= revision or full and model.wants and not Fmt.current(model.wants, since) then return dirty(not full) end
		UI.reader.awaited = awaited
		if not full then return UI.drawShown(false, facts) end
		if cursor ~= ent.cursor or row ~= ent.row then stop, facts = nil, nil end
		publish(ent, model, items, stop, facts)
	end
end
local draw = WC.Perf.Wrap("Compendium", function()
	cancelPaint()
	if not (UI.page and UI.page:IsVisible()) then return end
	local ent = nav:Top()
	local model
	if not UI.reader.place and ent.place.kind == "home" and not FX.asked() then
		-- Home's stops are known before the distances. Mount without an
		-- inline work slice and let the viewport grow alongside the scan.
		model = modelFor(ent, Store.warmPace)
		Rows.beginViewport()
	else
		model = Store.press(modelFor, ent)
	end
	cancelPaint()
	publish(ent, model)
end)
Compendium.BookRedraw = draw

function UI:Draw() draw() end
function UI:Later() UI.drawShown() end

-- whether a row's words (or the preview's) would read differently with the player at x, y: the
-- page is drawn again for a move only then (a step that changes no distance shown draws nothing)
function UI.wordsMoved(map, x, y)
	if map ~= UI.drawnMap then return true end
	if Rows.wordsMoved(map, x, y) then return true end
	return Preview.wordsMoved(map, x, y)
end

function UI.retext(map, x, y)
	Rows.retext(map, x, y)
	UI.drawShown()
	UI.drawnX, UI.drawnY = x, y
end

-- Moving through places -------------------------------------------------------------------------
local filters = {}
local function browse(place, options)
	nav:Push(place, options)
	local ent = nav:Top()
	if not ent.filter then ent.filter = place.filter or filters[place.id] end
end
-- The list's one reorder (orderRows' header): entered again, popped back to or shown again, every
-- view's held order is taken anew.
local function retake(ent)
	ent.reorder = true
	if not ent.positions then return end
	for _, view in pairs(ent.positions) do view.order = nil end
end
-- A push to an existing place pops back to it. Use the resulting depth
-- for both scroll restoration and the direction of the next content paint.
local function turnPage(previous)
	local ent, depth = nav:Top(), nav:Depth()
	Rows.setRestoreScroll(depth <= previous and ent.scroll or 0)
	if depth <= previous then retake(ent) end
	if depth ~= previous then
		UI.motion:Settle()
		UI.turn = { entry = ent, dir = depth > previous and 1 or -1 }
	end
	draw()
end
function UI.push(place, across)
	nav:Top().scroll = Rows.scroll()
	local depth = nav:Depth()
	across = across or P.door(nav:Top().place, place) == "across"
	browse(place, across and { across = true, path = P.pathOf(place) } or nil)
	Editor.done(true)
	turnPage(depth)
end
function UI.handBack()
	local from = nav.from
	nav:Reset()
	draw()
	from.back()
end
function UI.pop()
	if nav:ReturnTo() then return UI.handBack() end
	local depth = nav:Depth()
	if depth > 1 then UI.popTo(depth - 1) end
end
function UI.popTo(i)
	local depth = nav:Depth()
	if i >= depth then return end
	Editor.done(true)
	nav:PopTo(i)
	turnPage(depth)
end
-- a List's filter (its chips): the rows change at once, no slide. A filter is not a reorder: each
-- view keeps its held order with its place, so a view gone back to shows its rows where they were,
-- late rows after them (orderRows' header).
function UI.setFilter(key)
	local ent = nav:Top()
	if ent.filter == key or (not ent.filter and key == "all") then return end
	filters[ent.place.id] = key
	ent.positions = ent.positions or {}
	ent.positions[ent.filter or "all"] = { cursor = ent.cursor, row = ent.row, scroll = Rows.scroll(), order = ent.order }
	local old = ent.positions[key] or {}
	ent.filter, ent.order, ent.cursor, ent.row = key, old.order, old.cursor, old.row or 1
	Rows.resetScroll(old.scroll or 0)
	draw()
end

-- Cross and its legend ask for the same entry, including the primary action
-- on a full-page picture. Secure commands carry their own macro in row.action.
local function current()
	local ent = nav:Top()
	if ent.place.kind == "chart" then
		local hasVisit, waiting = MK.visitStatus()
		if hasVisit then
			return Row.Command({ action = { words = "Refresh", wait = waiting,
				fn = function() UI.priceVisit(ent.place, true) end } })
		end
	elseif ent.place.kind == "map" then
		local chosen = Map.chosen()
		local e = chosen and chosen.e
		if e then return Row.Thing({ dest = WC.Row.Place(P.thing(keyOf(e))) }) end
	else
		local it = Rows.padItem()
		if Row.IsStop(it) then return it end
	end
end

local function enter(it)
	if it.kind == "field" then return Editor.type(Rows.paintedForItem(it.index)) end
	local a = Row.Action(it)
	if a then
		if a.command == "filter" then return UI.setFilter(it.setFilter) end
		if a.command == "map" then return UI.openSubjectMap(it.map, it) end
		if a.command == "refresh" and MK.isVisit(it.quote) then return UI.priceVisit(nav:Top().place, true) end
	end
	-- a link to another tab (the Counter's Sell on this item): that tab, this page beneath it
	if it.dest and it.dest.place.kind == "link" then
		local Pages = Src.Pages()
		if not Pages then return end
		local top = nav:Top().place
		return Pages.Open(it.dest.place.open, it.dest.place.arg, { key = "compendium:" .. top.id, tab = "Compendium", trail = { "Compendium", P.name(top) },
			back = function() if Pages.ShowTab then Pages.ShowTab("Compendium") end draw() end })
	end
	if it.dest then UI.push(it.dest.place) end
end

-- Keep the controller's binding and any armed press. Reload just the
-- callbacks owned by this file.
local host = WC.Kept("WowCompanionCompendium/BookTab/Cross")
host.row, host.draw = current, draw
function host.active() return not WC.Mouse() and WC.IsFocused(UI.page) end
function host.later() UI:Later() end
function host.open(it)
	local action = Row.Action(it)
	local words = action and action.words or it.kind == "field" and "Search" or it.dest and P.name(it.dest.place)
	if words then return { words = words, fn = function() enter(it) end } end
end
function host.rowOf(ident)
	return Rows.paintedByIdent(ident)
end
UI.cross = UI.cross or WC.RowCross(UI, host)
-- the d-pad: up and down along the stops (Home's tiles by line), left and right the row's amount,
-- else a tile on the same line, else the List's filter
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
	local it = dx ~= 0 and Rows.padItem()
	if it and it.step then return it.step(dx) end
	if Rows.move(dx, dy) or dy ~= 0 then return end
	if UI.model and UI.model.chips then return UI.turnChip(dx) end
	if Preview.isChartable() then
		Preview.toggleMapView()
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
		local subject = Map.heatKey()
		if subject then add("Heat", function()
			local now = Map.heatKey()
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
					ent.source, ent.cursor, ent.row = source, nil, 1
					Rows.resetScroll(nil)
					draw()
				end)
			end
			return entries
		end
		if it and it.e and it.map and it.placed and WC.Aim.Can() then
			local sub = Store.read(UI.reader,P.subject,it.e, it.map, it.placed, it.service)
			if sub and Store.anchored(sub.placed) then
				add("Guide me", function() GD.start(sub) end)
			end
		end
		-- cross is the row's own press, held: its page is entered from here
		if it and it.dest and it.action and it.action.hold then
			add("Open", function()
				local r = current()
				if r then open(r) end
			end)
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
			for _, p in ipairs(FX.HOME_PICKS) do
				if p.key ~= curKey then
					local name = p.short or p.name
					local label = ("|T%s:16:16:0:0|t %s"):format(FX.pickIcon(p), name)
					add(label, function()
						FX.SetHomePick(slot, p.key)
						draw()
					end)
				end
			end
		end
		if Map.isShown() then heat() end
	end
	return entries
end
function UI.padMenu()
	local stop = Rows.padStop()
	local it = Rows.padItem()
	local ident = Rows.ident(stop)
	return UI.more(it, function()
		local at = Rows.padStop()
		return Rows.ident(at) == ident and Rows.padItem()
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
		local c = Map.chosen()
		return c and Store.read(UI.reader,P.subject,c.e, nav:Top().place.map, c.placed)
	end
	local it = WC.Mouse() and Rows.selectedItem() or Rows.padItem()
	if it and it.e and it.map then return Store.read(UI.reader,P.subject,it.e, it.map, it.placed, it.service) end
	local top = nav:Top().place
	if top.kind == "thing" then return Store.read(UI.reader,P.subject,(P.thingOf(top.key))) end
end

GD.setSubject(function()
	local place = nav:Top().place
	local ground = place.kind == "map" and Map.ground()
	return not ground and subjectRow(), ground, place.map
end)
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
Editor.box:SetScript("OnTextChanged", function(self, userInput)
	if userInput then WC.Input() end
	if not Editor.typing then return end
	Editor.target.set(self:GetText())
	draw()
end)
Editor.box:SetScript("OnEnterPressed", WC.InputHandler(function() Editor.done(true) end))
Editor.box:SetScript("OnEscapePressed", WC.InputHandler(function() Editor.done(false) end))
WC.KeptHook(UI, "findFocus", Editor.box, "OnEditFocusLost", function() Editor.done(true) end)
-- the box lives while its row does: the row gone from the screen (the window closed, another tab
-- or place, the row repainted as another thing) lets it go, the words kept; asked each frame the
-- box is shown (Buying's stood alone over the world when the window closed, 2026-12-05)
Editor.box:SetScript("OnUpdate", function()
	local b = Editor.boxRow
	if not (b and b:IsVisible() and b.entry and b.entry.key == Editor.target.key) then Editor.done(true) end
end)
if firstLoad and SimpleControllerKeyboard and SimpleControllerKeyboard.OnClosed then
	SimpleControllerKeyboard.OnClosed(function(served) if served == Editor.box then Editor.done(true) end end)
end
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
	place.map, place.items, place.fromPointer = map, Rows.items(), WC.Mouse()
	if r and not r.e then
		place.subject = { map = map, travel = r.travel, name = r.name, cols = r.cols, atlas = r.atlas, key = r.key, placed = r.placed }
	else
		local e = r and r.e or top.place.kind == "thing" and P.thingOf(top.place.key)
		place.subject = Store.read(UI.reader,P.subject,e, map, r and r.placed, r and r.service)
	end
	UI.push(place)
end

function UI:VerbMenu(it, b)
	if not it then return end
	local ent = nav:Top()
	if b.stop ~= Rows.selected() and it.kind == "thing" then Rows.choose(b.stop) end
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
	local clear = CreateFrame("Button", nil, Rows.contentFrame())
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
	local field = WC.Mouse() and Rows.paintedField() or nil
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
-- rows are doors (no selection), and Market rows only ever offer Open.
local function dockRows(width)
	local p = nav:Top().place
	if not UI.model or p.set == "spells" then return 0 end
	if p.set == "market" then
		for _, it in ipairs(UI.model.items) do
			if Row.Kind(it, p.id) == "thing" and it.dest then return 1 end
		end
		return 0
	end
	local guide = p.kind == "thing" and P.thingOf(p.key)
	local n = guide and 1 or 0
	local seen = {}
	for _, it in ipairs(UI.model.items) do
		local open = Row.Kind(it, p.id) == "thing" and it.dest
		if open or it.kind == "thing" then
			local map = it.map or it.zone
			local canGuide = guide or it.e and it.map
			local buys = it.action and it.action.hold
			local k = (open and 1 or 0) + (map and 2 or 0) + (canGuide and 4 or 0) + (buys and 8 or 0)
			if not seen[k] then
				seen[k] = true
				local verbs = {}
				if open then verbs[1] = { label = "Open" } end
				-- the most a purchase's words come to, so the dock holds still as listings arrive
				if buys then
					for _, label in ipairs({ "Fewer", "More", "Buy " .. Recipe.TERMS_SAMPLE }) do verbs[#verbs + 1] = { label = label } end
				end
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
	UI.laidW, UI.laidH = W, H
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
	Rows.layout(left, WELL_PAD, beside and 0 or reserve, UI.shift)
	UI.light:SetShown(beside or full)
	UI.light:ClearAllPoints()
	UI.light:SetPoint("TOPLEFT", x, 0)
	UI.light:SetPoint("BOTTOMRIGHT")
	Preview.setBounds(beside or full, x, WELL_PAD, reserve)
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
	UI.wait = WC.PageWait(UI.header.progress, function()
		if UI.page and UI.page:IsVisible() and UI.model then header(nav:Top()) end
	end)
	UI.chipBar = S.Chips(p)
	UI.chipBar:SetPoint("TOPLEFT", WELL_PAD, -WELL_PAD)
	UI.chipBar:SetPoint("TOPRIGHT", -WELL_PAD, -WELL_PAD)
	UI.body = CreateFrame("Frame", nil, p)
	UI.body:SetPoint("TOPLEFT")
	UI.body:SetPoint("BOTTOMRIGHT")
	UI.shift = CreateFrame("Frame", nil, UI.body)
	UI.shift:SetPoint("TOPLEFT")
	UI.shift:SetSize(UI.body:GetWidth(), UI.body:GetHeight())
	UI.dark = S.Well(UI.shift, "you", S.DEEPER)
	UI.light = S.Well(UI.shift, "claude")
	Rows.build(UI.shift)
	Preview.build(UI.shift)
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

WC.KeptEvents("WowCompanionCompendium/SpellData", "SPELL_DATA_LOAD_RESULT", function(_, _, id, ok)
	id = R.Arrived("spell", id, ok)
	if id and UI.page and UI.page:IsVisible()
		and ((UI.wants and UI.wants.spells[id]) or Preview.wantsSpell(id) or nav:Top().place.key == "spell:" .. id) then
		if UI.wants then UI.wants.spells[id] = nil end
		dirty()
	end
end)
WC.KeptEvents("WowCompanionCompendium/QuestLog", {
	"QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN",
	"UNIT_QUEST_LOG_CHANGED", "QUEST_LOG_CRITERIA_UPDATE",
}, function(_, event, unit)
	if event == "UNIT_QUEST_LOG_CHANGED" and unit and unit ~= "player" then return end
	if not (UI.page and UI.page:IsVisible()) then return end
	local place = nav:Top().place
	if place.set == "spells" then return end
	if place.kind == "home" or place.kind == "thing" then return dirty() end
	for _, it in ipairs(Rows.items()) do
		if (it.e and B.QuestsAt(it.e)) or (it.key and it.key:find("^quest:")) then return dirty() end
	end
end)
C.SpellRecent.OnDirty(function(id)
	FX.indexSpell(id)
	if not (UI.page and UI.page:IsVisible()) then return end
	local place = nav:Top().place
	local key = place.key or ""
	if place.kind == "home" or place.set == "spells" or key:match("^npc:") or key:match("^spell:") then
		dirty()
	end
end)
function UI.aimChanged() dirty() end
if firstLoad then WC.Aim.OnChange(function() UI.aimChanged() end) end

-- the tests open a place as a step does: Home, then the List of a door or a filter
Compendium.BookModes = {}
Compendium.BookModes[1] = { set = "nearby", filter = "all" }
for _, k in ipairs(B.KINDS) do Compendium.BookModes[#Compendium.BookModes + 1] = { set = "nearby", filter = k.key } end
for _, set in ipairs({ "todo", "recording" }) do
	Compendium.BookModes[#Compendium.BookModes+1] = { set = set, filter = "all" }
	for _, t in ipairs(B.TASKS[set]) do Compendium.BookModes[#Compendium.BookModes+1] = { set = set, filter = t.key } end
end
Compendium.BookModes[#Compendium.BookModes+1] = { set = "zones" }
Compendium.BookModes[#Compendium.BookModes + 1] = { set = "market", filter = "all" }
Compendium.BookModes[#Compendium.BookModes + 1] = { set = "market", filter = "gone" }
Compendium.BookModes[#Compendium.BookModes + 1] = { set = "market", filter = "every" }
Compendium.BookModes[#Compendium.BookModes + 1] = { set = "haul", filter = "all" }
Compendium.BookModes[#Compendium.BookModes + 1] = { set = "haul", filter = "ever" }
Compendium.BookModes[#Compendium.BookModes + 1] = { home = true }
-- A link enters a drawable place. Back at that boundary returns to its caller.
function Compendium.OpenPlace(from, place)
	nav:Reset()
	if place then browse(place) end
	nav:Link(from)
	Rows.setRestoreScroll(0)
	local Pages = Src.Pages()
	if Pages and Pages.ShowTab then Pages.ShowTab("Compendium") end
	draw()
end
function Compendium.OpenFrom(from, key)
	Compendium.OpenPlace(from, P.thing(key))
end
do
	local Pages = Src.Pages()
	if Pages and Pages.Opens then
		Pages.Opens("thing", function(key, from) Compendium.OpenFrom(from, key) end)
		Pages.Opens("compendium", function(place, from) Compendium.OpenPlace(from, place) end)
		Pages.Opens("chart", function(arg, from)
			local id, house = arg, nil
			if type(arg) == "table" then id, house = arg.item or arg.id, arg.house end
			if tonumber(id) then Compendium.OpenPlace(from, P.chart(tonumber(id), house)) end
		end)
	end
end
function Compendium.BookMode(i)
	local m = Compendium.BookModes[i]
	nav:Reset()
	if not m.home then
		local names = { nearby = "Nearby", todo = "To do", zones = "Zones", haul = "Haul", market = "Market" }
		nav:Push(P.list(m.set, nil, names[m.set]))
		nav:Top().filter = m.filter
		nav:Top().order = nil
	end
	Rows.setRestoreScroll(0)
	draw()
end

local wrap = WC.Perf.Wrap
UI.retext = wrap("Compendium retext", UI.retext)
UI.wordsMoved = wrap("Compendium words moved", UI.wordsMoved)

function UI.bindPage(p)
	cancelPaint()
	-- The body measures the page. Only the fixed-size child moves.
	if not UI.motion then
		UI.motion = WC.Motion.Group(UI.body)
		UI.swap = UI.motion:Swap({ place = function(shift, x)
			local pixel = S.Pixel(shift)
			shift:SetPoint("TOPLEFT", UI.body, "TOPLEFT", math.floor(x / pixel + .5) * pixel, 0)
		end })
	end
	UI.header.back:SetScript("OnEnter", function(self)
		local name = nav:BackName(P.name)
		if not name then return end
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText(name)
		GameTooltip:Show()
	end)
	UI.header.back:SetScript("OnLeave", function() GameTooltip:Hide() end)
	UI.body:SetScript("OnSizeChanged", function(_, width, height)
		if width == UI.laidW and height == UI.laidH then return end
		UI.shift:SetSize(width, height)
		UI.lay()
		dirty()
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
			local it = Rows.padItem()
			if it and it.step then out[#out + 1] = { "DIRPADHORIZONTAL", it.stepWords }
			elseif UI.model and UI.model.chips then out[#out + 1] = { "DIRPADHORIZONTAL", "Kind" }
			elseif Preview.isChartable() then out[#out + 1] = { "DIRPADHORIZONTAL", Preview.isMapView() and "Prices" or "Map" } end
			return out
		end,
	}
	-- circle pops while there is a place under the top; at Home it clears the words asked, else it is
	-- the window's own
	local function setCircle() p.pad.circle = (UI.model and UI.model.clear and Editor.clear) or ((nav:Depth() > 1 or nav:ReturnTo()) and UI.pop) or (FX.asked() and Editor.clear) or nil end
	if hadPad then setCircle() end
	UI.since = UI.since or 0
	local function foreground()
		Map.refreshLive()
		-- A complete viewport needs no spare buttons while its facts refresh.
		if (Rows.pending() or UI.model and UI.model.placeholder) and not Store.spent() and UI.reservedFrame ~= WC.WorkStats.frames then
			UI.reservedFrame = WC.WorkStats.frames
			Rows.reserve()
		end
		Map.fogMore()
	end
	if UI.reader then UI.reader.close() end
	UI.reader = Store.mount(changed,Rows.stage,foreground)
	p:SetScript("OnUpdate", WC.Perf.Wrap("Compendium tick", function(_, elapsed)
		Store.wake()
		if UI.waiting or Map.pending() then Store.viewport() else Store.wakeViewport() end
		setCircle()
		Map.follow()
		Map.drawArrow()
		-- Tick the single header wait bar per frame (matching ToolPage.lua's showWait contract).
		local ent = nav:Top()
		local wasActive = UI.wait:Active()
		local _, hasWork = updateWait(ent, false)
		if wasActive and not hasWork then
			if UI.model and UI.model.waiting then
				dirty()
			else
				updateWait(ent, true)
				header(ent)
			end
		elseif not wasActive and hasWork then
			header(ent)
		end
		UI.since = UI.since + elapsed
		if UI.since < 0.5 then return end
		UI.since = 0
		Preview.updateMapGuide()
		if UI.listDirty then return end

		local map, x, y = player()
		if map ~= UI.drawnMap then return dirty() end
		local moved = x and (x ~= UI.drawnX or y ~= UI.drawnY) and UI.wordsMoved(map, x, y)
		-- places solved and records of things shown, while the things listed stayed: their rows made
		-- again in place (the whole page only when they cannot be)
		if next(touched) then
			if not UI.patch(touched) then return dirty() end
			wipe(touched)
		end
		if moved then UI.retext(map, x, y) end
	end))
	WC.KeptHook(UI, "pageHide", p, "OnHide", function()
		cancelPaint()
		UI.turn = nil
		UI.cross.Cancel()
		if UI.wait then UI.wait:Cancel() end
		UI.waiting = false
		Store.focus(nil)
		Store.follow("lookahead",1,{})
		Store.asking("map",nil)
		Map.stopWarmPins()
		if not p:IsShown() and p.host and p.host.clearAnchor then p.host.clearAnchor() end
		MK.clearVisit()
		UI.deferredQuote = nil
		Rows.clearHover()
		Rows.rowTip(nil)
		UI.reader.close()
		UI.reader = nil
		Editor.done(true)
		Store.wake()
	end)
	WC.KeptHook(UI, "pageShow", p, "OnShow", function()
		if not UI.reader then UI.reader = Store.mount(changed,Rows.stage,foreground) end
		if p.host and p.host.setAnchor then p.host.setAnchor(10, Rows.paintedSelected() or UI.shift) end
		C.Read()
		retake(nav:Top())
		draw()
		Map.warmPins()
		setCircle()
	end)
	-- what the Market's reads, the trades and the bags say changes while the page is open (a scan, a
	-- purchase and its steps, a post, an auction up or gone, what is carried, in the purse or in the mail): a Market
	-- list's rows, an item's page and a recipe's say it, so the page again at the next tick
	local function again() dirty() end
	UI.bus = UI.bus or WC.Module("Compendium")
	local bus = UI.bus
	bus:On("INPUT_MODE", function() if p:IsVisible() then Map.stopPointer(); draw() end end)
	bus:On("COMBAT_CHANGED", function(inCombat)
		if inCombat then Editor.done(true) end
		dirty()
	end)
	bus:On("MARKET_SCAN", function()
		MK.invalidate()
		again()
	end)
	bus:On("AH_BOUGHT", again)
	bus:On("AH_BUY", again)
	bus:On("MAIL_CHANGED", again)
	bus:On("AUCTION_POSTED", again)
	UI.changes = UI.changes or CreateFrame("Frame")
	local changes = UI.changes
	changes:RegisterEvent("AUCTION_HOUSE_SHOW")
	changes:RegisterEvent("AUCTION_HOUSE_CLOSED")
	changes:RegisterEvent("BAG_UPDATE_DELAYED")
	changes:RegisterEvent("PLAYER_MONEY")
	changes:RegisterEvent("PLAYER_TARGET_CHANGED")
	changes:RegisterEvent("OWNED_AUCTIONS_UPDATED")
	changes:SetScript("OnEvent", function(_, event)
		if event == "AUCTION_HOUSE_CLOSED" then MK.clearVisit() end
		again()
	end)
end

local function bindSubmodules()
	Map.bind({
		top = function() return nav:Top() end,
		isPageVisible = function() return UI.page and UI.page:IsVisible() end,
		isWaiting = function() return UI.waiting end,
		getItems = Rows.items,
		onRedraw = function() UI.drawShown() end,
		onOpen = function(place) UI.push(place) end,
		onMore = function(owner) UI.showMore(owner, UI.more()) end,
		onMapPlace = Preview.drawMapChrome,
	})
	Rows.bind({
		top = function() return nav:Top() end,
		getReader = activeReader,
		isPageVisible = function() return UI.page and UI.page:IsVisible() end,
		onAnchor = function(row)
			if UI.page and UI.page:IsVisible() and UI.page.host and UI.page.host.setAnchor then
				UI.page.host.setAnchor(10, row or UI.shift)
			end
		end,
		onDrawShown = function() UI.drawShown() end,
		onAttachSearch = function() UI.attachSearch() end,
		onVerbMenu = function(entry, row) UI:VerbMenu(entry, row) end,
		onOpen = function(entry) UI.cross.Plain(entry) end,
		onOpenThing = open,
		getHold = function() return UI.hold end,
		pressSurface = function(b, action, viewport, ident) WC.RowPressSurface(UI, b, action, viewport, ident) end,
	})
	Preview.bind({
		top = function() return nav:Top() end,
		getReader = activeReader,
		getModel = function() return UI.model end,
		isWaiting = function() return UI.waiting end,
		hasHomeRoom = function() return UI.homeRoom end,
		isDeferredQuote = function(place) return UI.deferredQuote == place end,
		onPriceVisit = function(place, refresh) UI.priceVisit(place, refresh) end,
		onDrawShown = function() UI.drawShown() end,
		onShowMore = function(owner) UI.showMore(owner, UI.more()) end,
	})
end
bindSubmodules()

function UI.mount(p)
	build(p)
	UI.bindPage(p)
end
if firstLoad then
	WC.Window.AddTab("Compendium", function(p) UI.mount(p) end, { combat = true })
elseif UI.page then
	UI.bindPage(UI.page)
end
