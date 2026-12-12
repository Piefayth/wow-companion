-- The Compendium tab in the Companion window: what Harvest saw, browsed as places one at a time
-- (player/research/compendium-navigation-design-2026-12-04.md, made without reading this code on
-- purpose; the player, 2026-12-04: "there is no notion of depth in these nested menus", "organized
-- like a database not organized around how a user would actually use it", "the map should go to
-- what you're looking at", "nice and browsable"; the player chose it to be built, "as long as we can
-- revert if big miss": the tag pre-compendium-nav is the state before it).
-- One place fills the page at a time, and the places are a stack (Nav.lua): Home at the bottom;
-- cross on a row pushes the place it names, circle pops one; nothing else changes depth. Four kinds
-- of place: Home (the search, the doors to Nearby, To do and Zones with their counts, and tiles for
-- the commonest needs with the nearest one's distance; while words are typed, what they match in
-- their place, under the search, circle clearing them); a List (a set of things, one a row:
-- Nearby, this map's things nearest first; To do; Zones; a zone's things; a need's answers; all of
-- one section of a thing, "All 23 wares"); a Thing (one thing's page: what
-- it does for you, what it gives, what it takes, what is still unknown; an NPC or object Harvest saw,
-- an item, a quest); and the Map. The stack is the one truth: the trail along the top is its names
-- since the last door that went across (to an NPC's zone, another record: a new trail at that
-- place's own path, Home > Zones > Durotar, and the back arrow then naming where it goes, "< Grull";
-- player/research/compendium-breadcrumb-audit-2026-12-08.md, option B)
-- (the middle folded into "n more" when it does not fit), the foot names where circle goes ("Nearby",
-- never "Back"), and each entry keeps its filter, the row its cursor was on (by its identity, never a
-- row number) and its scroll, so a pop puts the page back as it was left.
-- A list holds two things only: headings (small gold capitals over a line, never a stop, never
-- pressed, always open) and rows (one thing each, its icon first, a chevron when it goes deeper);
-- pressing a row never changes the list it is in. A section too long to show whole shows its first
-- rows and a last row, "All 23 wares", a door to a List of them.
-- With room for a preview, the rows are on the left and beside them is
-- the preview of the row under the cursor: a map over a few lines of what it is, where it stands and
-- what is still unknown about it ("?"), so walking a list shows each thing without going in. The
-- preview's map shows the nearest thing with a place reading outward from the cursor: the row's
-- thing, else the page's thing, else the page's zone; it eases from one framing to the next (a
-- target and a current, the current moved only by the easing, frame-rate independent), each new
-- selection only moving the target. Pins have no plate behind them: the art is drawn dimmer and a
-- little greyer under them, each icon its own soft shadow, and only the chosen one is larger with a
-- gold ring.
-- The page holds one Blizzard cursor stop. Up and down walk its rows. Left and right
-- walk tiles, change a filter or switch the preview. Cross acts or enters, circle goes
-- back, square guides and triangle opens More.
-- With the mouse a door, a tile or a command is lit while the pointer is on it, the preview
-- showing it, and one click goes in or acts; it is never selected. A record selects on one
-- click, stays lit and opens on two. Its preview offers Open, Guide me and Show on map where
-- available. Right-click opens More. A record under the pointer shows its tooltip and leaves the
-- selection in place.
-- Lists that depend on where the player stands are sorted when entered and when popped back to;
-- while looked at, distances tick in place and rows never move under the cursor: a thing new to
-- the list goes after the rows held. Loading (the player, 2026-12-09: readiness per thing, the layout
-- holding still while data arrives): a page draws what it has as soon as its own things are known, and
-- says what it still waits on in its one status, a bar in the header band where its count stands
-- otherwise; a list whose order waits on something (the journal, a row's place) shows no rows until it
-- is known, then its rows in their order, which stay; Home's values are blank until known.
-- Only Harvest's records and what the game says of a thing (a creature's title, an item's name):
-- nothing of a database (the player: "leave db out in first pass").
local C = HarvestChecklist
local Src = C.Sources
if not (Src.Companion() and Src.Companion().AddTab) then return end

local B, R = C.Book, C.Game
local S = WC.Style
local Fmt, Store, FX, MK = C.BookFormat, C.BookStore, C.BookIndex, C.BookMarket
local P, Item, Entity, List = C.BookPlaces, C.BookItemModel, C.BookEntityModel, C.BookListModel
local Map, GD, L, Loot = C.BookMap, C.BookGuide, Store.loading, C.BookLootModel
local E, MP = Map.E, Map.MP
local nav = C.BookNav or WC.Nav.New(P.home())
C.BookNav = nav
local UI = C.BookUI or {
	rowPool = {}, headPool = {}, facts = {}, items = {}, stops = {}, sel = 1,
	ROW_LEAD = 40, ROW_TAIL = 28, ROW_GAP = 8, ROW_PAD = 8, ROW_UNDER = 2, HEAD_OPEN = 22,
	changed = {}, touched = {}, rowSaid = {}, editor = {}, pinShown = {}, fogShown = 0, fogLaid = {},
}
C.BookUI = UI
Map.bind(UI, nav)
local Editor = UI.editor
local changed, touched, rowSaid = UI.changed, UI.touched, UI.rowSaid
local keyOf, placeOf, ART = Fmt.keyOf, Store.placeOf, Fmt.ART
local best, nameOf, zoneName, lastMap, player = Fmt.best, Fmt.nameOf, Fmt.zoneName, Fmt.lastMap, Fmt.player
local yards, money, join, plural = Fmt.yards, Fmt.money, Fmt.join, Fmt.plural
local levels, whereWords, gapsOf, says, todosOf = Fmt.levels, Fmt.whereWords, Fmt.gapsOf, Fmt.says, Fmt.todosOf

local ROW_H, HEAD_H = 32, 36 -- a row, a heading (16 over its words, 8 under): the window's spacing (Style.lua's lists)
local PAD = S.HEAD_PAD -- the trail's words from the header band's left end
local WELL_PAD = S.PANEL_PAD -- a well's contents from its every edge
local MAP_INSET = 2 -- UI.mini and UI.chart sit 2 units inside UI.preview for their Style.BarkRim
-- Home's tiles: a tile's height, its least width, the gap between tiles (as many across as fit, up
-- to five: their width the page's, UI.tileW). A tile reads down its middle: the icon on the stone,
-- the need's name (two lines' room, never cut: a word too long for its tile has a short name, p.short),
-- the nearest's distance at its foot (none until known: the page's status says what it waits on)
local TILE = { h = 108, min = 92, gap = 8, most = 5, icon = 36 } -- its picture large enough for the bark rim (Style.Icon)
local STATUS_W = 240 -- the page's one status: its bar in the header band, where its count is once nothing is arriving

local ARROW = C.MapArt.LOOK.arrow
local REACTION = { "hated", "hostile", "unfriendly", "neutral", "friendly", "honored", "revered", "exalted" }

local firstLoad = UI.mount == nil

local function window() local Comp = Src.Companion() return Comp and Comp.window and Comp.window() end

-- the rows column's width at the page's width (the design, section 6: one rule at every size)
local function split(w) return math.floor(math.max(240, math.min(340, w * 0.55))) end
-- Home's: the preview 38% of the page, 240 to 360 wide (its map at least 236 x 141), the rows the
-- rest; a page that leaves the rows under three tiles across has no preview, the rows all of it
function UI.homeSplit(w)
	local rows = w - S.SEAM - 12 - math.floor(math.max(240, math.min(360, w * 0.38)))
	if rows < 2 * WELL_PAD + 12 + 3 * TILE.min + 2 * TILE.gap then return w end
	return rows
end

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
	if place.kind == "thing" or place.set == "section" then
		local owner = place.key or (place.arg or ""):match("^(.-)|")
		if owner == key then return tostring(GetTime()) end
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
	elseif place.set == "todo" then
		if pmap and e.maps[pmap] and B.Holds(e, "all") then
			local base = P.thingRow(e, pmap, true, px, py)
			local secs = {}
			for _, td in ipairs(todosOf(e, base.placed)) do
				if (filter == "all" or filter == td.key) and not secs[td.key] then secs[td.key] = true end
			end
			local words = {}
			for _, t in ipairs(B.TODO) do if secs[t.key] then words[#words + 1] = t.key .. "|" .. sig(base) end end
			return #words > 0 and table.concat(words, ";") or nil
		end
	end
	return row and sig(row) or nil
end

-- A changed membership needs the whole list. A changed value only needs its row.
local REACHED = { dialog = true, vendor = true, trainer = true, offer = true, handin = true, kill = true, loot = true }
Store.OnDirty(function(kind, key, e, record, at)
	local place = nav:Top().place
	if kind == "item" then
		MK.arrived(key, List.marketFill)
		if Fmt.askedItems[key] then UI.soon() end
	elseif kind == "quest" then
		UI.soon()
	elseif kind == "map" then
		if place.set == "zone" and place.arg == key then UI.listDirty = true end
	elseif kind == "evidence" then
		local sub = E.sub
		if sub and sub.e and sub.e.npc == key and sub.map == e and Map.isFusedEntry(sub.e, e) then UI.heated = true end
	elseif kind == "rerank" then
		if place.kind == "home" then nav:Top().order = nil end
	elseif kind == "record" then
		changed[key] = true
		if e then
			local said, saying = rowSaid[key], rowSaying(e)
			if said ~= saying then
				if said and saying then touched[key] = true else UI.listDirty = true end
			end
		end
		local guide = GD.cur
		if REACHED[record] and guide and guide.key == key and at and at >= guide.since then GD.found() end
	elseif kind == "place" then
		changed[key], touched[key] = true, true
	else
		if key then changed[key] = true end
		UI.listDirty = true
	end
end)

local function heatOptions(e, map)
	return { heat = UI.heat, fused = Map.isFusedEntry(e, map),
		drawn = E.sub and E.sub.e == e and E.sub.map == map and E.drawn }
end
local function factLines(it, placed)
	local out = {}
	local e = it and it.e
	local pmap, px, py = player()
	if it and it.tile then
		local f = it.pick.fact and B.FACTS[it.pick.fact]
		if e and it.unchecked then
			local d = B.Distance(it.placed, px, py)
			out[#out + 1] = ("Nearest unchecked: %s%s"):format(nameOf(e), d and (", " .. yards(d)) or "")
			out[#out + 1] = ("? %s"):format(f.check)
		elseif e then
			out[#out + 1] = ("Nearest: %s, %s"):format(nameOf(e), it.right)
		elseif it.right == "unchecked" then
			out[#out + 1] = "None checked here yet"
			out[#out + 1] = ("? %s"):format(f.check)
		else
			out[#out + 1] = it.right == "--" and "None seen yet" or it.right == "elsewhere" and "None seen here" or it.right
		end
		return out
	end
	if it and it.zone then
		out[1] = ("%s seen"):format(it.right)
		if it.mark then out[2] = "? to fill in" end
		return out
	end
	if not e then
		if it and it.why then out[#out + 1] = it.why end
		for _, w in ipairs(it and it.whyLines or {}) do out[#out + 1] = w end
		return out
	end
	if e.unseen then out[#out + 1] = S.GREY .. "Others only|r"
	elseif it.placed and it.placed.claimed then out[#out + 1] = S.GREY .. "Place: others'|r"
	elseif it.map then
		local n = #Store.othersAt(e, it.map)
		if n > 0 then out[#out + 1] = ("%sOthers: %s|r"):format(S.GREY, plural(n, "place", "places")) end
	end
	local word = B.Word(e)
	-- a creature's level and kills follow below; avoid emitting them twice via says()
	local about = word == "creature" and join({ Fmt.titleOf(e), Fmt.CLASS[e.class or ""] }, ", ") or says(e, word)
	if about ~= "" then out[#out + 1] = about end
	local when, on = Fmt.during(e)
	if when then out[#out + 1] = ("Holiday: %s (%s)"):format(when, on and "on now" or "off") end
	if it.why then out[#out + 1] = it.why end
	if it.map and it.map == pmap then
		UI.previewWhere = not it.pending and whereWords(it.placed, px, py, true, true) or nil
		out[#out + 1] = it.pending and "Finding where it stands" or UI.previewWhere
	elseif it.map then
		out[#out + 1] = ("In %s"):format(zoneName(it.map))
	else
		out[#out + 1] = "Place not recorded"
	end
	if e.npc then
		local reaction = REACTION[e.reaction or 0]
		local status = join({ reaction and (reaction:sub(1, 1):upper() .. reaction:sub(2)) or nil, levels(e) }, ", ")
		if status ~= "" then out[#out + 1] = status end
		if e.kills > 0 then out[#out + 1] = ("Killed %s"):format(S.Count(e.kills)) end
		local worth, skin, coin = Loot.killWorth(e.npc)
		if worth then
			out[#out + 1] = ("Kill worth %s"):format(money(worth))
			if skin > 0 then out[#out + 1] = ("Skinning %s"):format(money(skin)) end
			if coin > 0 then out[#out + 1] = ("Coin %s"):format(money(coin)) end
		end
	end
	local heat = Entity.heatRow(e, it.map, placed, heatOptions(e, it.map))
	if heat then out[#out + 1] = "Heat: " .. heat[2] end
	for _, td in ipairs(it.todoWords or {}) do out[#out + 1] = ("? %s"):format(td.words) end
	if not it.todoWords then
		for _, g in ipairs(gapsOf(e)) do out[#out + 1] = ("? %s"):format(g.words) end
	end
	return out
end
UI.factLines = factLines

-- the preview for the cursor's item: the nearest thing with a place reading outward from the
-- cursor (the design, section 6): the row's thing, else the page's thing, else the page's zone
-- the item the preview is about: the Chart's, the row's (an item row), else the page's (an item's)
function UI.previewItem(it, top)
	if top.place.kind == "chart" then return top.place.item end
	if it and it.e then return nil end
	if it and (it.item or (it.link and it.link.item)) then return it.item or it.link.item end
	if top.place.kind == "thing" then return tonumber(top.place.key:match("^item:(%d+)$")) end
end
UI.CHART_RANGES = { { 86400, "a day" }, { 7 * 86400, "a week" }, { 14 * 86400, "14 days" }, { 30 * 86400, "a month" }, { nil, "all" } }
function UI.readWords(r)
	if r.live then return ("Listing buyout at %s: %s"):format(date("%b %d, %H:%M:%S", r.t) or "", money(r.low)) end
	return ("%s    cheapest %s    %s"):format(date("%b %d, %H:%M", r.t) or "", money(r.low),
		r.gone > 0 and ("%d left by then"):format(r.gone) or "none seen leaving")
end
function UI.readTip(owner, r)
	if not r then
		if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
		return
	end
	GameTooltip:SetOwner(owner, "ANCHOR_CURSOR")
	GameTooltip:SetText(UI.readWords(r))
	GameTooltip:Show()
end
-- the Chart's band: the read under its cursor, then the range's statistics
function UI.chartLines(ent, f)
	local out = {}
	local priced = {}
	for _, r in ipairs(f.reads) do if r.low then priced[#priced + 1] = r end end
	ent.read = math.max(1, math.min(ent.read or #priced, #priced))
	local r = not WC.Mouse() and priced[ent.read]
	if r then out[#out + 1] = UI.readWords(r) end
	local span = UI.CHART_RANGES[ent.range or 3]
	local from = span[1] and time() - span[1] or 0
	local lows = {}
	for _, x in ipairs(priced) do if not x.live and x.t >= from then lows[#lows + 1] = x.low end end
	table.sort(lows)
	if #lows > 0 then
		out[#out + 1] = ("%s: middle %s    low %s    high %s    %s"):format(span[2], money(lows[math.floor((#lows - 1) / 2) + 1]), money(lows[1]),
			money(lows[#lows]), plural(#lows, "read", "reads"))
	end
	return out, r
end
-- Under Home's map, the zone's facts (the player's pick of three: the mock's): how much of it is
-- walked, with its bar, then what Home counted there (UI.model.homeFacts); values on one edge. The
-- walked share is of the cells with ground to walk, counted again only when the map's clear
-- cells change. map nil hides them.
function C.WalkedShare(map)
	local m = map and C.Map(map)
	if not m then return nil end
	local memo = UI.zoneWalked
	if not (memo and memo.map == map and memo.stamp == C.ClearStamp(map)) then
		local walked, off = 0, 0
		for _ in pairs(C.Whole(map)) do walked = walked + 1 end
		for _ in pairs(C.Off(map)) do off = off + 1 end
		memo = { map = map, stamp = C.ClearStamp(map), share = walked / math.max(1, m.cols * m.rows - off) }
		UI.zoneWalked = memo
	end
	return memo.share
end
-- the hierarchical summary under the map or chart, made at its first use (a second run of this file keeps it)
function UI.summary()
	UI.factSummary = UI.factSummary or S.Summary(UI.preview)
	return UI.factSummary
end
function UI.zoneFactRows(map)
	local rows = {}
	local share = C.WalkedShare(map)
	if share then
		rows[1] = { "Walked", ("%d%%"):format(math.floor(share * 100 + 0.5)), share, sample = "100%" }
		for _, f in ipairs(map == player() and UI.model.homeFacts or {}) do rows[#rows + 1] = f end
	end
	return rows
end
function UI.zoneFacts(map, y, maxH)
	return UI.summary():Set(UI.zoneFactRows(map), MAP_INSET, y, math.max(1, UI.preview:GetWidth() - 2 * MAP_INSET), maxH)
end

-- A recipe's preview (Item.recipePeek; player/research/profession-catalog-design-2026-12-08.md, 2), laid
-- as the item block and the Counter's panel are: the head (the product's picture, 32, its name in
-- gold, its run and skill under it), the presence sentence in slate, then the facts in two columns,
-- each label (LABEL, Small, on its value's baseline) in one column as wide as the widest, its value
-- (Body, wrapped in its column; a second line Small) beside it and its cost on the edge the table's
-- money stands on (under the value where the column would be too narrow beside it: PEEK_LEAST). Under them the
-- materials as a table in a container (Style.lua's rule for tables): each row one line, its picture,
-- its name (cut to its column, never wrapped), its count and its cost in columns of their own, every
-- other row banded; the total under a rule, its money coin under coin with theirs (Style.Money).
-- Rows the height cannot hold give way to one saying how many more, the total kept. Open is the
-- legend's and the mouse's button, never words here. One pool of each part, laid again at every draw
-- (UI.peekLines: every word shown, the recipe's name first).
UI.PEEK_LEAST = 90 -- the least a fact's value is given beside its cost
if firstLoad then UI.peekLines, UI.peekIcons, UI.peekBands = {}, {}, {} end
function UI.hidePeek()
	for _, f in ipairs(UI.peekLines) do f:Hide() end
	for _, t in ipairs(UI.peekIcons) do S.Icon(UI.preview, t, nil) end
	for _, t in ipairs(UI.peekBands) do t:Hide() end
	if UI.peekBox then UI.peekBox:Hide() end
	if UI.peekRule then UI.peekRule:Hide() end
end
function UI.drawPeek(peek, y)
	local PADX, GAP, ICON, COL, AIR, ROW_ICON = 8, 10, 32, 12, 5, 18
	local P = UI.preview
	local W = P:GetWidth() - 8
	local x0, right = 4 + PADX, 4 + W - PADX
	local room = math.max(1, right - x0)
	local floor = -(P:GetHeight() - 4)
	UI.hidePeek()
	local used, icons, bands = 0, 0, 0
	-- a line of words: its face, colour, top left (or top right, by right edge), its width (0: its own,
	-- one line) and whether it may wrap; -> its height
	local function words(face, text, colour, x, top, w, wraps, point)
		used = used + 1
		local f = UI.peekLines[used]
		if not f then
			f = P:CreateFontString(nil, "OVERLAY", S.FONT[face])
			UI.peekLines[used] = f
		end
		f:SetFontObject(S.FONT[face])
		f:SetJustifyH(point == "TOPRIGHT" and "RIGHT" or "LEFT")
		f:SetWordWrap(wraps and true or false)
		f:SetMaxLines(wraps and 0 or 1)
		f:SetWidth(w)
		f:SetText(text)
		f:SetTextColor(colour[1], colour[2], colour[3], colour[4] or 1)
		f:ClearAllPoints()
		f:SetPoint(point or "TOPLEFT", P, "TOPLEFT", x, top)
		f:Show()
		return wraps and UI.measureText(face, text, w) or UI.measureText(face, "0", 0)
	end
	local function picture(icon, cx, cy, box)
		icons = icons + 1
		local t = UI.peekIcons[icons] or P:CreateTexture(nil, "ARTWORK")
		UI.peekIcons[icons] = t
		S.Icon(P, t, icon, false, box)
		t:ClearAllPoints()
		t:SetPoint("CENTER", P, "TOPLEFT", cx, cy)
	end
	local below = S.Baseline(S.SIZE.row, S.SIZE.caption) -- a Small word on a Body word's baseline
	-- the head
	picture(peek.icon, x0 + ICON / 2, y - 2 - ICON / 2, ICON)
	local tx = x0 + ICON + 8
	local tw = math.max(1, right - tx)
	local h = words("row", peek.name, S.GOLD, tx, y - 2, tw, true)
	h = h + 2 + words("caption", peek.sub, S.CAPTION, tx, y - 4 - h, tw, true)
	y = y - math.max(ICON + 2, h + 4) - GAP
	if peek.presence then
		y = y - words("caption", peek.presence, UI.UNSEEN, x0, y, room, true) - GAP
	end
	-- the facts: one label column, the values beside it, their costs at the right edge
	local labelW = 0
	for _, f in ipairs(peek.facts) do
		if f.label then labelW = math.max(labelW, UI.measureText("caption", f.label, 0)) end
	end
	local vx = x0 + labelW + COL
	local vroom = math.max(1, right - vx)
	local edge = right - PADX -- every sum's right edge: the facts' costs and the table's
	for i, f in ipairs(peek.facts) do
		if f.label and i > 1 then y = y - 4 end
		local face = f.quiet and "caption" or "row"
		local costW = f.cost and UI.measureText("row", f.cost, 0) or 0
		local beside = f.cost and edge - vx - costW - COL >= UI.PEEK_LEAST
		if f.label then words("caption", f.label, S.LABEL, x0, y - (f.quiet and 0 or below), 0) end
		local vh = words(face, f.text, f.quiet and S.CAPTION or S.PARCHMENT, vx, y, beside and (edge - vx - costW - COL) or vroom, true)
		if f.cost then
			if beside then words("row", f.cost, S.PARCHMENT, edge, y, 0, false, "TOPRIGHT")
			else vh = vh + 2 + words("row", f.cost, S.PARCHMENT, edge, y - vh - 2, 0, false, "TOPRIGHT") end
		end
		y = y - vh - 4
	end
	-- the materials: a table in a container
	local mats = peek.materials
	if #mats > 0 then
		y = y - GAP + 4
		y = y - words("caps", "MATERIALS", S.GOLD, x0, y, 0) - 6
		local pitch = S.SIZE.row + 2 * AIR
		local costs, countW, costW = {}, 0, 0
		for i, m in ipairs(mats) do
			costs[i] = m.cost and S.Money(m.cost) or (m.checking and "checking" or "—")
			countW = math.max(countW, UI.measureText("row", ("x%g"):format(m.count), 0))
			costW = math.max(costW, UI.measureText("row", costs[i], 0))
		end
		local total = peek.total
		local totalWords = total and (total.checking and "checking" or S.Money(total.copper))
		if totalWords then costW = math.max(costW, UI.measureText("row", totalWords, 0)) end
		-- the rows the height holds, the total's line and a line of how many more kept
		local foot = total and pitch + 6 or 0
		local fit = math.max(0, math.floor((y - floor - 2 - foot) / pitch))
		local shown = #mats <= fit and #mats or math.max(0, fit - 1)
		local costEnd = edge
		local countEnd = costEnd - costW - COL
		local nameX = x0 + PADX + ROW_ICON + 6
		local nameW = math.max(1, countEnd - countW - COL - nameX)
		local top = y
		for i = 1, shown do
			local m = mats[i]
			local rowTop = y
			y = y - AIR
			picture(m.icon, x0 + PADX + ROW_ICON / 2, y - S.SIZE.row / 2, ROW_ICON)
			words("row", m.name, m.unseen and UI.UNSEEN or S.PARCHMENT, nameX, y, nameW, false)
			words("row", ("x%g"):format(m.count), S.PARCHMENT, countEnd, y, 0, false, "TOPRIGHT")
			words("row", costs[i], m.cost and S.PARCHMENT or S.CAPTION, costEnd, y, 0, false, "TOPRIGHT")
			y = y - S.SIZE.row - AIR
			if i % 2 == 0 then
				bands = bands + 1
				local b = UI.peekBands[bands] or S.Band(P)
				UI.peekBands[bands] = b
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", P, "TOPLEFT", x0 + 1, rowTop)
				b:SetSize(room - 2, rowTop - y)
				b:Show()
			end
		end
		if shown < #mats then
			y = y - AIR
			words("caption", ("and %d more"):format(#mats - shown), S.CAPTION, nameX, y - below, nameW, false)
			y = y - S.SIZE.row - AIR
		end
		if totalWords then
			y = y - 6
			UI.peekRule = UI.peekRule or S.Hairline(P, "ARTWORK")
			UI.peekRule:SetColorTexture(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.3)
			UI.peekRule:ClearAllPoints()
			UI.peekRule:SetPoint("TOPLEFT", P, "TOPLEFT", x0 + PADX, y + 3)
			UI.peekRule:SetWidth(room - 2 * PADX)
			UI.peekRule:Fit()
			UI.peekRule:Show()
			y = y - AIR
			words("row", total.least and "At least" or "Total", S.LABEL, nameX, y, nameW, false)
			words("row", totalWords, total.checking and S.CAPTION or S.PARCHMENT, costEnd, y, 0, false, "TOPRIGHT")
			y = y - S.SIZE.row - AIR
		end
		UI.peekBox = UI.peekBox or S.Container(P)
		UI.peekBox:Set(x0, top, room, top - y)
	end
	for i = used + 1, #UI.peekLines do UI.peekLines[i]:Hide() end
end
local function previewContents()
	UI.previewSubject = nil
	UI.hidePeek()
	local it = UI.items[UI.stops[UI.shownStop()] or 0]
	local top = nav:Top()
	-- Preview the same recipe from its profession, search, or an item's recipe links.
	local spell = it and it.go and it.go.key and tonumber(it.go.key:match("^recipe:(%d+)$"))
	if spell then
		Map.noMap()
		UI.chart:Hide()
		UI.chartShown, UI.previewChartable = nil, false
		if UI.previewRule then UI.previewRule:Hide() end
		for _, f in ipairs(UI.facts) do f:Hide() end
		UI.summary():Hide()
		UI.peekSpell = spell
		UI.drawPeek(Item.recipePeek(spell), -4)
		return
	end
	UI.peekSpell = nil
	if top.place.kind == "chart" then MK.priceVisit(top.place) end
	local item = Src.Market() and UI.previewItem(it, top)
	local q = MK.visit
	if not (q and q.place == top.place and q.id == item) then q = nil end
	local f = item and MK.facts(top.place.house or (q and q.house) or MK.house(), item, true)
	if q and f then WC.ChartQuote(f.reads, q.look, q.house, item) end
	local showPrices = q ~= nil
	for _, r in ipairs(f and f.reads or {}) do if r.low then showPrices = true break end end
	UI.previewChartable = showPrices and top.place.kind == "thing"
	local fullChart = top.place.kind == "chart"
	if fullChart or (showPrices and not UI.previewMap) then
		Map.noMap()
		-- under the chart: the item's price facts as rows, then the row's own words (a bag item's
		-- count and worth); on the Chart level, the read under the cursor
		local lines, cursor, rows = {}, nil, {}
		if fullChart then
			lines, cursor = UI.chartLines(top, f or { reads = {} })
			if WC.Mouse() then
				UI.chartFilters(top)
			end
		else
			rows = MK.priceRows(f, q)
			for _, l in ipairs(it and not it.e and it.whyLines or {}) do lines[#lines + 1] = l end
		end
		-- A quote owns one caption throughout the visit, including an unavailable or pending read.
		local quote = fullChart or top.place.kind == "thing" and top.place.key == "item:" .. item
		if quote then table.insert(lines, 1, q and MK.quoteLabel(q) .. ": " .. MK.quoteWords(q) or "Listings: not checked") end
		UI.chart:Show()
		local summaryW = math.max(1, UI.preview:GetWidth() - 2 * MAP_INSET)
		if not fullChart and UI.mapMax then
			local chartRoom = UI.preview:GetHeight() - MAP_INSET - WELL_PAD - UI.summary():Measure(rows, summaryW) - MAP_INSET
			for i = 1, math.min(#UI.facts, #lines) do
				local face = lines[i]:find("^|cffffd100") and "row" or "caption"
				local height = quote and i == 1 and S.SIZE.caption
					or UI.measureText(face, lines[i], math.max(1, UI.preview:GetWidth() - WELL_PAD))
				chartRoom = chartRoom - height - S.CLEAR
			end
			local chartCeil = math.max(UI.mapMax, math.floor(chartRoom))
			local chartMin = math.min(chartCeil, math.max(1, math.floor(UI.preview:GetHeight() / 2)))
			local wantChartH = math.floor(math.min(chartCeil, math.max(chartMin, chartRoom)))
			UI.chart:SetHeight(wantChartH)
			-- Guard against frame pixel-snapping rounding GetHeight() up past chartRoom and trimming the summary
			if chartRoom >= chartMin and UI.chart:GetHeight() > chartRoom then
				UI.chart:SetHeight(math.max(1, wantChartH - math.ceil(UI.chart:GetHeight() - chartRoom)))
			end
		end
		local span = UI.CHART_RANGES[fullChart and (top.range or 3) or 3]
		UI.chart:Inspect(WC.Mouse() and UI.readTip or nil)
		UI.chart:Plot(f and f.reads or {}, nil, cursor, span[1], nil, UI.chartShown == top.place.id)
		UI.chartShown = top.place.id
		local startY = -(MAP_INSET + UI.chart:GetHeight() + WELL_PAD + (fullChart and WC.Mouse() and 32 or 0))
		local maxH = math.max(0, UI.preview:GetHeight() + startY - MAP_INSET)
		local y = UI.summary():Set(rows, MAP_INSET, startY, summaryW, maxH) - S.CLEAR
		for i = 1, 8 do
			local fs = UI.facts[i]
			if lines[i] then
				-- the thing's name, in gold, is the preview's heading: Body; its lines Small
				fs:SetFontObject(lines[i]:find("^|cffffd100") and S.FONT.row or S.FONT.caption)
				fs:SetWordWrap(not (quote and i == 1))
				fs:SetText(lines[i])
				fs:ClearAllPoints()
				fs:SetPoint("TOPLEFT", UI.preview, "TOPLEFT", 4, y)
				fs:SetWidth(UI.preview:GetWidth() - 8)
				fs:Show()
				y = y - math.floor(fs:GetStringHeight() + 4)
			else
				fs:Hide()
			end
		end
		return
	end
	UI.chart:Hide()
	UI.chartShown = nil
	local sub
	if it and it.e and it.map then
		sub = { e = it.e, map = it.map, placed = it.placed or placeOf(it.e, it.map), set = UI.items }
	elseif it and it.map and it.placed then
		-- a place of no thing (where a quest's objective ticked): its spots, marked with the row's art
		sub = { map = it.map, placed = it.placed, atlas = it.atlas, set = UI.items }
	elseif it and it.zone then
		sub = { map = it.zone, whole = true }
	elseif top.place.kind == "thing" then
		local e = P.thingOf(top.place.key)
		local at = e and (e.maps[player() or 0] and player() or lastMap(e))
		if e and at then
			local placed, pending = placeOf(e, at)
			sub = { e = e, map = at, placed = placed, pending = pending }
		end
		-- A map-only record is a fallback, not a point to frame in preference
		-- to a later placed source. The active row above still owns its preview.
		if not e then
			for _, x in ipairs(UI.items) do
				if x.e and x.map then
					local placed = x.placed or placeOf(x.e, x.map)
					if B.Place(placed) then
						sub = { e = x.e, map = x.map, placed = placed, set = UI.items }
						break
					end
					sub = sub or { e = x.e, map = x.map, set = UI.items }
				end
			end
		end
	end
	if not sub and top.place.kind == "list" and top.place.set == "zone" and type(top.place.arg) == "number" then
		sub = { map = top.place.arg, whole = true, set = UI.items }
	end
	if not sub then sub = { map = player(), set = UI.items, overview = true } end
	if not sub.overview or top.place.kind == "home" or top.place.set == "nearby" then UI.previewSubject = sub end
	local lines, thingRows, zoneRows
	local pageThing = top.place.kind == "thing" and P.thingOf(top.place.key) or nil
	local rowHasOwn = it and (it.e or it.tile or it.zone or it.why or (it.whyLines and #it.whyLines > 0))
	if top.place.kind == "home" and not (it and it.e) then
		-- Home's picture names what it shows (the place), never the row's own words ("Find anything")
		lines = { ("|cffffd100%s|r"):format(zoneName(sub.map) or "") }
		zoneRows = UI.zoneFactRows(sub.map)
	elseif pageThing and not rowHasOwn then
		-- A creature's or object's own page shows its hierarchical summary via Style.Summary,
		-- and keeps showing it while hovering/selecting its own door/command rows.
		thingRows, UI.previewWhere = Entity.thingFactRows({ e = pageThing, map = sub.map, placed = sub.placed, pending = sub.pending }, sub.placed, heatOptions(pageThing, sub.map))
		lines = {}
	else
		lines = factLines(it or (pageThing and { e = pageThing, map = sub and sub.map, placed = sub and sub.placed }) or nil, sub.placed)
	end
	-- Frame the map once, inside the space left by the actual caption lines or summary:
	-- whole-zone views stay at their natural 3:2 proportion (UI.mapMax), while framed previews
	-- grow cleanly into reclaimed room above the summary (E.maxHeight) without clipping or letterboxing.
	local summaryW = math.max(1, UI.preview:GetWidth() - 2 * MAP_INSET)
	local room = UI.preview:GetHeight() - MAP_INSET - WELL_PAD
	if thingRows and #thingRows > 0 then
		room = room - UI.summary():Measure(thingRows, summaryW) - MAP_INSET
	else
		for i = 1, math.min(#UI.facts, #lines) do
			local face = lines[i]:find("^|cffffd100") and "row" or "caption"
			room = room - UI.measureText(face, lines[i], math.max(1, UI.preview:GetWidth() - WELL_PAD)) - S.CLEAR
		end
		if zoneRows and #zoneRows > 0 then
			room = room - 14 - UI.summary():Measure(zoneRows, summaryW) - MAP_INSET
		end
	end
	if UI.mapMax then
		local mapCeil = E.maxHeight and E.maxHeight(sub, UI.mini:GetWidth(), room) or UI.mapMax
		local mapMin = math.min(mapCeil, math.max(1, math.floor(UI.preview:GetHeight() / 2)))
		local wantMapH = math.floor(math.min(mapCeil, math.max(mapMin, room)))
		UI.mini:SetHeight(wantMapH)
		-- Guard against frame pixel-snapping rounding GetHeight() up past room and silently trimming detail rows
		if room >= mapMin and UI.mini:GetHeight() > room then
			UI.mini:SetHeight(math.max(1, wantMapH - math.ceil(UI.mini:GetHeight() - room)))
		end
	end
	if top.place.kind == "home" and not UI.homeRoom then Map.noMap() else Map.drawMap(sub) end
	local y = -(UI.mini:IsShown() and (MAP_INSET + UI.mini:GetHeight() + WELL_PAD) or S.CLEAR)
	for i = 1, 8 do
		local f = UI.facts[i]
		local line = lines[i]
		if line then
			-- the thing's name, in gold, is the preview's heading: Body; its lines Small
			f:SetFontObject(line:find("^|cffffd100") and S.FONT.row or S.FONT.caption)
			f:SetWordWrap(true)
			f:SetText(line)
			f:ClearAllPoints()
			f:SetPoint("TOPLEFT", UI.preview, "TOPLEFT", S.CLEAR, y)
			f:SetWidth(UI.preview:GetWidth() - WELL_PAD)
			f:Show()
			y = y - math.floor(f:GetStringHeight() + S.CLEAR)
		else
			f:Hide()
		end
	end
	if not UI.previewRule then
		UI.previewRule = UI.preview:CreateTexture(nil, "ARTWORK")
		UI.previewRule:SetHeight(1)
		local c = S.BRONZE
		UI.previewRule:SetColorTexture(c[1], c[2], c[3], 0.6)
	end
	UI.previewRule:ClearAllPoints()
	-- the place's name stands midway between the map's foot and this rule, by its body (measured
	-- on the window: with the rule 6 under the lines' foot the name stood 1.5 px high)
	UI.previewRule:SetPoint("TOPLEFT", UI.preview, "TOPLEFT", S.CLEAR, y - 3)
	UI.previewRule:SetPoint("TOPRIGHT", UI.preview, "TOPRIGHT", -S.CLEAR, y - 3)
	UI.previewRule:SetShown(top.place.kind == "home")
	if thingRows then
		local maxH = math.max(0, UI.preview:GetHeight() + y - MAP_INSET)
		UI.summary():Set(thingRows, MAP_INSET, y, summaryW, maxH)
	elseif zoneRows then
		local zy = y - 14
		local maxH = math.max(0, UI.preview:GetHeight() + zy - MAP_INSET)
		UI.summary():Set(zoneRows, MAP_INSET, zy, summaryW, maxH)
	else
		UI.summary():Hide()
	end
end
local function drawPreview()
	UI.layVerbs()
	previewContents()
	UI.layHeadVerbs()
	UI.drawTrail()
end
-- the picture shown drawn again: the Map's, else the preview
function UI.drawShown()
	if nav:Top().place.kind == "map" then Map.drawMapPlace(nav:Top()) else drawPreview() end
end

function UI.solid(owner, layer, sub)
	local t = owner:CreateTexture(nil, layer, nil, sub)
	t:SetColorTexture(1, 1, 1, 1)
	return t
end
-- A tile's own art (Home's needs), made on the row that first shows one: a slab of the lighter
-- stone outlined in full bronze, the need's icon on the stone itself (no socket behind it: a box in
-- a box, the dark square behind icons the player names; visual critique r3), its selection
-- Ember (Style.lua)
function UI.tileArt(b)
	if b.art then return b.art end
	local art = { all = {} }
	art.slab = b:CreateTexture(nil, "BACKGROUND", nil, 1)
	art.slab:SetPoint("TOPLEFT", 1, -1)
	art.slab:SetPoint("BOTTOMRIGHT", -1, 1)
	S.Stone(art.slab, "claude")
	art.all[1] = art.slab
	local c = S.BRONZE
	for _, side in ipairs({ { "TOPLEFT", "TOPRIGHT", true }, { "BOTTOMLEFT", "BOTTOMRIGHT", true },
		{ "TOPLEFT", "BOTTOMLEFT", false }, { "TOPRIGHT", "BOTTOMRIGHT", false } }) do
		local t = b:CreateTexture(nil, "BORDER")
		t:SetColorTexture(c[1], c[2], c[3], S.CONTAINER_LINE)
		t:SetPoint(side[1])
		t:SetPoint(side[2])
		if side[3] then t:SetHeight(1) else t:SetWidth(1) end
		art.all[#art.all + 1] = t
	end
	b.art = art
	return art
end
function UI.ident(stop)
	local i = UI.stops[stop]
	return i and S.Ident(UI.items, i)
end
local function bindRow(b)
	b:SetScript("OnMouseDown",function(self,button)
		if button=="RightButton" then
			local r=self.item
			self.menuPage,self.menuIdent,self.menuMap,self.menuObject=nav:Top(),UI.ident(self.stop),r and (r.map or r.zone),r and r.e and keyOf(r.e)
		end
	end)
	b:SetScript("OnEnter", function(self)
		if not WC.Mouse() then return end
		UI.hover(self.stop)
		if not self.stop then UI.rowTip(self) end
	end)
	b:SetScript("OnLeave", function(self)
		self.menuPage=nil
		if UI.tipRow == self then UI.rowTip(nil) end
		if self.stop and UI.hoverAt == self.stop then UI.hover(nil) end
	end)
	b:SetScript("OnClick", function(self, button)
		-- shift-clicked, the thing's link into the chat box the player has open
		local l = self.item and self.item.link
		local link = l and (l.item and "item:" .. l.item or l.spell and "spell:" .. l.spell or l.quest and "quest:" .. l.quest)
		if button == "LeftButton" and WC.ChatLink(link) then return end
		if not self.stop then return end
		if button == "RightButton" then
			local r=self.item
			local valid=self.menuPage==nav:Top() and r and self.menuIdent==UI.ident(self.stop) and self.menuMap==(r.map or r.zone) and self.menuObject==(r.e and keyOf(r.e))
			self.menuPage=nil
			if valid then UI.rowMenu(self) end
			return
		end
		-- a thing is selected (its preview follows it), a place is gone into
		if WC.Mouse() and UI.selects(self.item) then return UI.choose(self.stop) end
		UI.cross(self.stop)
	end)
	-- a double-click opens the thing its first click selected (the game runs this in place of OnClick
	-- for the second click); never a door's, whose first click already went in and left another row
	-- under the pointer
	b:SetScript("OnDoubleClick", function(self, button)
		if button ~= "LeftButton" or not WC.Mouse() or not self.stop then return end
		local it = self.item
		if self.stop == UI.sel and it and UI.ident(self.stop) == nav:Top().cursor and UI.selects(it) and it.go then UI.cross(self.stop) end
	end)
end
local function makeRow(i)
	local b = WC.ChildFrame("Button", UI.content, true)
	b:SetHeight(ROW_H)
	-- the search's field (Home's Find, a box to type in), every list's (Style.Field), the magnifier
	-- at its right
	b.field = S.Field(b)
	-- One lamp for the pointer or the controller cursor.
	b.lit = S.Lamp(b)
	b.band = S.Band(b)
	b.band:SetPoint("TOPLEFT", 1, 0) -- inside its container's side lines
	b.band:SetPoint("BOTTOMRIGHT", -1, 0)
	b.field:SetShown(false)
	-- the hairline under a row, as every list's (Style.lua)
	b.rule = S.Hairline(b, "BACKGROUND", 3)
	b.rule:SetPoint("BOTTOMLEFT", 10, 0)
	b.rule:SetPoint("BOTTOMRIGHT", -10, 0)
	b.rule:SetVertexColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.14)
	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetPoint("CENTER", b, "LEFT", 20, 0)
	b.chev = b:CreateTexture(nil, "OVERLAY")
	b.chev:SetSize(16, 16)
	b.chev:SetPoint("RIGHT", -8, 0)
	b.chev:SetAtlas("uitools-icon-chevron-right")
	b.chev:SetVertexColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3])
	b.right = b:CreateFontString(nil, "OVERLAY", S.FONT.caption)
	b.right:SetPoint("RIGHT", -28, S.Line(S.SIZE.row, S.SIZE.caption))
	b.right:SetJustifyH("RIGHT")
	b.right:SetWordWrap(false)
	b.name = b:CreateFontString(nil, "OVERLAY", S.FONT.row)
	b.name:SetPoint("LEFT", 40, S.Line(S.SIZE.row))
	b.name:SetPoint("RIGHT", b.right, "LEFT", -8, S.Baseline(S.SIZE.row, S.SIZE.caption))
	b.name:SetJustifyH("LEFT")
	b.name:SetWordWrap(false)
	b.dot = b:CreateTexture(nil, "OVERLAY")
	b.dot:SetSize(9, 9)
	b.dot:SetPoint("LEFT", b.icon, "TOPRIGHT", -3, -1)
	if WC.HasAtlas(ART.mark) then b.dot:SetAtlas(ART.mark) end
	b:SetPushedTexture([[Interface\Buttons\WHITE8X8]])
	b:GetPushedTexture():SetVertexColor(0, 0, 0, 0.35)
	-- with the mouse, the faint hover every list's rows have (Style.RowHover); the lamp is the selection's
	S.RowHover(b)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	bindRow(b)
	UI.rowPool[i] = b
	return b
end
local function makeHead(i)
	local f = WC.ChildFrame("Frame", UI.content, true)
	f:SetHeight(HEAD_H)
	f.text = f:CreateFontString(nil, "OVERLAY", S.FONT.caps)
	f.text:SetJustifyH("LEFT")
	f.right = f:CreateFontString(nil, "OVERLAY", S.FONT.caption)
	f.right:SetPoint("BOTTOMRIGHT", -28, 4) -- on the rows' values' edge
	f.line = WC.ChildFrame("Frame", f, true)
	f.line:SetHeight(16)
	f.line:SetPoint("LEFT", f.text, "RIGHT", 8, 0)
	f.line:SetPoint("RIGHT", f.right, "LEFT", -8, 0)
	S.VineLine(f.line, "Thin", false, true, true)
	UI.headPool[i] = f
	return f
end

-- a place's name on the trail: an item's in its quality's colour
local function trailName(place)
	local name = P.name(place)
	local item = place.kind == "thing" and tonumber(place.key:match("^item:(%d+)$"))
	local colour = item and ITEM_QUALITY_COLORS[R.ItemQuality(item) or -1]
	return colour and (colour.hex .. name .. "|r") or name
end
-- the back control: the arrow, and the name of where it goes when the trail does not show it (back
-- leaves the run, Nav.BackLeaves: "< Grull", the breadcrumb audit's rule 4), at most BACK_NAME wide
local BACK_NAME = 140
local function drawBack(name)
	UI.backText:SetWidth(0)
	UI.backText:SetText(name or "")
	UI.backText:SetShown(name ~= nil)
	local w = 24
	if name then
		local tw = math.min(BACK_NAME, UI.backText:GetStringWidth())
		UI.backText:SetWidth(tw)
		w = w + tw + 2
	end
	UI.back:SetWidth(w)
end
-- the trail's crumbs, the run's (Nav.Crumbs: going across starts a new trail at the place's own
-- path), folded when they do not fit (Nav.Fold); a path crumb not on the stack opens its place across
local function drawTrail()
	local list = WC.Nav.Crumbs(nav, trailName)
	local names, at = {}, {}
	for i, c in ipairs(list) do names[i], at[i] = c.text, c.at or (c.place and c.place.id) or "back" end
	local backName = UI.back:IsShown() and WC.Nav.BackLeaves(nav) and trailName(nav:Under().place) or nil
	local indRoom = UI.indicators and UI.indicators:Draw() or 0
	local startX = PAD + indRoom
	-- laid out again only when its words, its room or the back button changed: a draw that leaves
	-- the trail as it was touches none of its frames (the player saw the head stutter)
	local count = UI.waiting and ""
		or nav:Top().place.kind == "home" and UI.model.homeKnown
		or UI.model and nav:Top().place.kind == "list" and (UI.model.right or (UI.model.count and tostring(UI.model.count))) or ""
	if count ~= UI.countText then
		UI.countText = count
		UI.count:SetText(count)
	end
	local verbsW = UI.headVerbsW or 0
	UI.count:ClearAllPoints()
	UI.count:SetPoint("RIGHT", UI.trail, "RIGHT", -(S.HEAD_END + verbsW), S.HeadLine(S.SIZE.row))
	UI.status:ClearAllPoints()
	UI.status:SetPoint("RIGHT", UI.trail, "RIGHT", -(S.HEAD_END + verbsW), 0)
	local countW = verbsW + (UI.waiting and (STATUS_W + 12) or (count or "") ~= "" and (UI.count:GetStringWidth() + 12) or 0)
	local backW = UI.back:IsShown() and 24 or 0
	if backName then
		UI.measure:SetFontObject(S.FONT.caption)
		UI.measure:SetText(backName)
		backW = 24 + math.min(BACK_NAME, UI.measure:GetStringWidth()) + 14
	end
	local room = UI.trail:GetWidth() - startX - backW - S.HEAD_END - countW - 16
	local key = table.concat(names, "\1") .. "\2" .. table.concat(at, ",") .. "\2" .. startX .. "\2" .. room .. "\2" .. tostring(UI.back:IsShown())
		.. "\2" .. (backName or "") .. "\2" .. verbsW
	if key == UI.trailKey then return end
	UI.trailKey = key
	UI.back:ClearAllPoints()
	UI.back:SetPoint("LEFT", UI.trail, "LEFT", startX - 6, 0)
	drawBack(backName)
	UI.trailCrumbs:Lay(WC.Nav.Fold(list, function(texts) return UI.trailCrumbs:Fits(texts, room) end), startX + backW, room)
end

-- the chips (a List's filter, Style.Chips), the one on gold
local function drawChips(model)
	UI.chipBar:SetShown(model.chips ~= nil)
	if model.chips then UI.chipBar:Set(model.chips, model.chip, UI.setFilter) end
end

-- The rows column, Home's tiles. A list is laid out as numbers first (UI.slots: each item's top,
-- height and place, its stop, line and column), and frames are given only to the items in view
-- and a view's height either side (UI.paint): a list's frames are as many as its view holds, never
-- as many as its rows (the Market's 7,597 items once made 7,597 buttons, kept for the session and
-- walked at every draw, 2026-12-04). The scroll is the page's own (UI.vscroll): the content frame
-- is the view's size and the rows are placed at their top less the scroll, so no frame grows with
-- a list's length. The numbers too are laid only as far as something asks: the view painted and a
-- scroll lay to the height they show (UI.layTo), a stop chosen to it (UI.layStop), a step of the
-- cursor to the line it goes to (UI.lines[l] lays to it); a list's rows past them are laid as it
-- comes to them (7,000 rows laid, and every one asked whether it is a stop, in the frame a Market list
-- came: 31 ms, then 8, 2026-12-09). UI.stops and UI.total are those laid so far, the list's whole once
-- all of it is (UI.rowsLaid.done).
if firstLoad then UI.slots, UI.slotOf, UI.lines, UI.painted, UI.vscroll, UI.total = {}, {}, {}, {}, 0, 0 end

-- the view's height and the farthest the scroll goes (of the rows laid: those asking lay past it first)
function UI.viewH() return math.max(1, UI.scroll:GetHeight() or 1) end
function UI.most() return math.max(0, UI.total - UI.viewH()) end

-- the row button of stop i, while it is painted
local function rowOf(i) return UI.painted[i] end

-- a row's icon, words and mark as item it says (each set only when it differs from what the row
-- shows: a page drawn again, or a row patched for a record, sets only what changed)
UI.DIM = { 0.55, 0.53, 0.5 }
UI.UNSEEN = { 0.76, 0.73, 0.66 }
-- Controller cross macros run through WCWinCross (pad.crossDown/crossUp); mouse clicks use the row surface.
local function padMacro()
	if WC.InCombat() or InCombatLockdown() or WC.Mouse() or not WC.IsFocused(UI.page) then return end
	local it = nav:Top().place.kind ~= "map" and UI.items[UI.stops[UI.padStop()] or 0]
	return it and it.secure or nil
end
function UI.combatOff(it)
	if not (it and WC.InCombat()) then return nil end
	if it.box then return "Fight" end
	return WC.CombatOff(it)
end
function UI.isFact(it) return P.rowKind(it) == "fact" end
function UI.paintRow(b, it)
	if it.wordsStale then UI.reword(it) end
	-- a mark of ours (Style.Mark) is drawn by Style.Icon as the game atlas it names
	local atlas = it.atlas and WC.HasAtlas((S.Mark(it.atlas))) and it.atlas or nil
	local icon = atlas or it.icon or false
	local isFact = UI.isFact(it) and not it.tile and not it.box and not it.colW
	if b.shownIcon ~= icon then
		b.shownIcon = icon
		S.Icon(b, b.icon, atlas or it.icon, atlas ~= nil, it.tile and TILE.icon or isFact and S.FACT.iconSize or 24)
	end
	-- an unseen thing (other players' claims alone): its name a little greyer, its icon fainter
	local unseen = (it.unseen or (it.e and it.e.unseen)) and true or false
	local fightOff = UI.combatOff(it)
	local name, right = it.name or "", fightOff or it.right or ""
	local factKV = isFact and right ~= ""
	local dim = (it.dim or fightOff) and "dim" or factKV and "factLabel" or unseen and "unseen" or "plain"
	if b.shownName ~= name then b.shownName = name b.name:SetText(name) end
	if it.placeholder and not fightOff then dim = "hint" end
	if b.shownDim ~= dim then
		b.shownDim = dim
		b.base = dim == "dim" and UI.DIM or dim == "factLabel" and S.LABEL or dim == "unseen" and UI.UNSEEN or dim == "hint" and S.FIELD_HINT or S.PARCHMENT
		UI.setLit(b, b.isLit)
	end
	local rightTone = factKV and (it.dim and "dim" or "value") or "caption"
	if b.shownRightTone ~= rightTone then
		b.shownRightTone = rightTone
		local rc = rightTone == "value" and S.PARCHMENT or rightTone == "dim" and UI.DIM or S.CAPTION
		b.right:SetTextColor(rc[1], rc[2], rc[3], rc[4] or 1)
	end
	local rowAlpha = fightOff and (S.DIM_ALPHA or 0.45) or 1
	if b.shownRowAlpha ~= rowAlpha then b.shownRowAlpha = rowAlpha b:SetAlpha(rowAlpha) end
	if b.shownUnseen ~= unseen then b.shownUnseen = unseen S.IconAlpha(b.icon, unseen and 0.6 or 1) end
	if b.shownRight ~= right then b.shownRight = right b.right:SetText(right) end
	b.dot:SetShown(it.mark and WC.HasAtlas(ART.mark) and not it.tile or false)
end
-- a row lit or not: the lamp, its name in gold over its own colour; the search's field by its own
-- rim (Style.Field), its words bright
function UI.setLit(b, on)
	on = on and true or false
	b.isLit = on
	local box, tile = b.form == "box", b.form ~= nil and b.form:find("^tile") ~= nil
	-- each kind its own state: a row the lamp and its name gold, the field its own rim and its
	-- words bright, a tile Ember alone (its name as at rest)
	b.lit:SetShown(on and not box and not tile)
	b.field:Lit(on and box)
	if tile then
		b.ember = b.ember or S.Ember(b)
		b.ember:SetShown(on)
	elseif b.ember then
		b.ember:SetShown(false)
	end
	local c = (on and not tile) and (box and S.PARCHMENT or S.GOLD) or b.base or S.PARCHMENT
	b.name:SetTextColor(c[1], c[2], c[3], c[4] or 1)
end
-- a memo of the most recently used: a key used is kept, one unused through a whole generation is let
-- go; recall(m, k) its value, keep(m, k, v), turn(m) between lays (a generation ends there once it
-- holds n keys: never within a lay, so a list longer than n is measured once, its keys all in the
-- generation it made)
function UI.memo(n) return { n = n, now = {}, was = {}, count = 0 } end
function UI.keep(m, k, v)
	if m.now[k] == nil then m.count = m.count + 1 end
	m.now[k] = v
end
function UI.turn(m)
	if m.count >= m.n then m.was, m.now, m.count = m.now, {}, 0 end
end
function UI.recall(m, k)
	local v = m.now[k]
	if v == nil then
		v = m.was[k]
		if v ~= nil then UI.keep(m, k, v) end
	end
	return v
end
-- the probes: words measured on font strings shown at no alpha (a hidden font string's wrapped height
-- is not one to trust, Style.List); the faces' sizes, which the interface's fonts may change, are in
-- every memo's key
function UI.probe(face)
	if not UI.probes then
		UI.probes = {}
		for _, f in ipairs({ "row", "caption", "caps" }) do
			local fs = UI.content:CreateFontString(nil, "OVERLAY", S.FONT[f])
			fs:SetAlpha(0)
			fs:SetPoint("TOPLEFT")
			UI.probes[f] = fs
		end
	end
	return UI.probes[face]
end
-- words wrapped at w: their height; w 0: one line's width
function UI.gauge(face, text, w)
	local fs = UI.probe(face)
	fs:SetWordWrap(w > 0)
	fs:SetMaxLines(0)
	fs:SetWidth(w)
	fs:SetText(text)
	return w > 0 and fs:GetStringHeight() or fs:GetStringWidth()
end
-- a row's height in a rows column W wide, from its words (the player, 2026-12-05: a seller's name cut
-- to "J...", a price's standing cut off the row's left; nothing of a row is ever cut): one line when
-- its name and the words at its right fit side by side with a pixel to spare (a probe's measure and
-- the row's drawing may differ by less), else two runs of lines, the name wrapped over the whole row
-- and the words wrapped under it (it.two). A list's rows are made anew at each draw, so the sizes are
-- kept by what decides them (the words, the faces' sizes, the width), the most recently used
-- A row of values in columns (it.cols; its section's columns it.colG: UI.layCols) lays them as its
-- section's mode says (UI.colRows); its height is the name's lines and the lines under it.
function UI.rowLead(it)
	local hasIcon = it.icon or (it.atlas and WC.HasAtlas(it.atlas))
	if UI.isFact(it) and not it.colG and not it.colW then
		return hasIcon and (S.FACT.padX + S.FACT.iconSize + S.PANEL_PAD) or S.FACT.padX
	end
	return hasIcon and UI.ROW_LEAD or S.PANEL_PAD
end
function UI.rowTail(it)
	if UI.isFact(it) and not it.colG and not it.colW then return S.FACT.padX end
	return UI.ROW_TAIL
end
UI.sizes = UI.sizes or UI.memo(4000)
function UI.rowSize(it, W)
	local name, right = it.name or "", it.right or ""
	local g = it.colG
	local fact = not g and UI.isFact(it)
	local lead = g and UI.ROW_LEAD or UI.rowLead(it)
	local cols = g and (table.concat(g.w, ",") .. "m" .. g.mode .. "u" .. tostring(g.under) .. "\0" .. table.concat(it.cols or {}, "\1") .. "\0" .. (it.under or "")) or ""
	local key = name .. "\0" .. right .. "\0" .. W .. "\0" .. lead .. "\0" .. (fact and (it.dim and "FD" or "F") or "A") .. "\0" .. cols .. "\0" .. tostring(select(2, UI.probe("row"):GetFont()))
		.. "\0" .. tostring(select(2, UI.probe("caption"):GetFont()))
	local size = UI.recall(UI.sizes, key)
	if not size and g then
		local lay = UI.colRows(it, W)
		local h = lay.nameH + 2 * UI.ROW_PAD
		if lay.numsBelow then h = h + UI.ROW_UNDER + lay.capH end
		if lay.underH > 0 then h = h + UI.ROW_UNDER + lay.underH end
		size = math.max(ROW_H, math.ceil(h)) * 2
		UI.keep(UI.sizes, key, size)
	elseif not size and fact then
		local room = W - lead - S.FACT.padX
		local hasRight = right ~= ""
		local lFace = (hasRight or it.dim) and "caption" or "row"
		local rFace = "row"
		size = S.FACT.rowH * 2
		if UI.gauge(lFace, name, 0) + (hasRight and UI.gauge(rFace, right, 0) + S.FACT.gap or 0) + 1 > room then
			local words = hasRight and UI.gauge(rFace, right, room) + S.FACT.wrapGap or 0
			size = math.max(S.FACT.rowH, math.ceil(UI.gauge(lFace, name, room) + words + 2 * S.FACT.air)) * 2 + 1
		end
		UI.keep(UI.sizes, key, size)
	elseif not size then
		local room = W - lead - UI.ROW_TAIL
		size = ROW_H * 2
		if UI.gauge("row", name, 0) + (right ~= "" and UI.gauge("caption", right, 0) + UI.ROW_GAP or 0) + 1 > room then
			local words = right ~= "" and UI.gauge("caption", right, room) + UI.ROW_UNDER or 0
			size = math.max(ROW_H, math.ceil(UI.gauge("row", name, room) + words + 2 * UI.ROW_PAD)) * 2 + 1
		end
		UI.keep(UI.sizes, key, size)
	end
	-- a row filled at its paint is laid at this height the next time, before its words are made
	if it.key then UI.keep(UI.filled, it.key .. "\0" .. W, size) end
	it.two = size % 2 == 1
	return math.floor(size / 2), it.two
end
UI.filled = UI.filled or UI.memo(4000)
-- Columns: a section whose rows are values side by side (a creature's drops: looted, a kill, each)
-- gives its heading the columns' titles (cols) and each row its values (cols); every column as wide as
-- the widest of its title and its values, right-aligned at the rows' values' edge, UI.COL_GAP apart:
-- never cut, the same place on every row of the section
UI.COL_GAP = 12
-- Intrinsic width (w=0) or wrapped height. Share the same bounded
-- measurements between the row, its heading and the preview.
UI.textMeasures = UI.textMeasures or UI.memo(4000)
-- the memo's key for words of face at w, the face's font as it is now (a caller measuring many words at
-- once, a long table's every value, reads it once)
local function fontKey(face, w)
	local path, size, flags = UI.probe(face):GetFont()
	return face .. "\0" .. (path or "") .. "\0" .. (size or 0) .. "\0" .. (flags or "") .. "\0" .. w .. "\0"
end
local function measured(face, w, at, text)
	if (text or "") == "" then return 0 end
	local key = at .. text
	local n = UI.recall(UI.textMeasures, key)
	if not n then
		n = math.ceil(UI.gauge(face, text, w))
		UI.keep(UI.textMeasures, key, n)
	end
	return n
end
function UI.measureText(face, text, w) return measured(face, w, fontKey(face, w), text) end
-- the faces' fonts as they are now, in one string (a layout is laid for them)
function UI.fonts() return fontKey("row", 0) .. fontKey("caption", 0) .. fontKey("caps", 0) end
-- the room columns of widths w take beside a name (a column of width 0 is not laid: none)
function UI.colsWidth(w)
	local s = 0
	for _, x in ipairs(w) do if x > 0 then s = s + x + UI.COL_GAP end end
	return s
end
-- the width of a name's longest word: the least room it is ever given beside columns (a word is
-- never cut, the player's photo); kept with the words' measures. at: the row face's key, when the
-- caller has it
function UI.longestWord(name, at)
	at = at or fontKey("row", 0)
	local key = at .. "\1" .. (name or "")
	local most = UI.recall(UI.textMeasures, key)
	if most then return most end
	most = 0
	for word in (name or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gmatch("%S+") do
		most = math.max(most, measured("row", 0, at, word))
	end
	UI.keep(UI.textMeasures, key, most)
	return most
end
-- each table's columns, shared by its heading and its rows (it.colG): their widths (w), the column
-- that may go under the name (under: Where's), and the table's mode, the first whose names' room
-- holds every row's longest word: 1 every column beside the name; 2 Where under the name, the others
-- beside it; 3 the name over the whole row, the other columns on a line under it, Where under them.
-- A table runs from a heading with columns on under headings without (a profession's runs under the
-- first's Skill), so its rows lay out alike from run to run. Read as the layout comes to them:
-- UI.layCols(items, W) is the reader, its to(i) reads through item i, and through the end of its
-- table when it is a table's (its widths are the whole table's)
function UI.layCols(items, W)
	local c = { j = 0 }
	local rowAt, capAt = fontKey("row", 0), fontKey("caption", 0)
	local function close()
		local g = c.g
		if not g then return end
		local floor = 0
		for _, it in ipairs(c.rows) do floor = math.max(floor, UI.longestWord(it.name, rowAt)) end
		local room = W - UI.ROW_LEAD - UI.ROW_TAIL
		local all = UI.colsWidth(g.w)
		local nums = all - (g.under and (g.w[g.under] + UI.COL_GAP) or 0)
		g.mode = room - all >= floor and 1 or (g.under and room - nums >= floor) and 2 or 3
		g.floor = floor
	end
	-- the next item read
	local function step()
		c.j = c.j + 1
		local it = items[c.j]
		local g = c.g
		if (it.heading or it.note) and (it.cols or not g) then
			close()
			c.g, c.rows = nil, {}
			if it.cols then
				g = { w = {} }
				c.g = g
				for j, title in ipairs(it.cols) do
					g.w[j] = measured("caption", 0, capAt, title)
					if title == P.WHERE then g.under = j end
				end
				it.colG, it.colW = g, g.w
			end
		elseif it.cols then
			if not g then
				g = { w = {} }
				c.g, c.rows = g, {}
			end
			for j, v in ipairs(it.cols) do g.w[j] = math.max(g.w[j] or 0, measured("caption", 0, capAt, v)) end
			it.colG, it.colW = g, g.w
			c.rows[#c.rows + 1] = it
		end
	end
	function c.to(i)
		while c.j < i do step() end
		local g = items[i] and items[i].cols and c.g
		if not g then return end
		while c.g == g and c.j < #items do step() end
		if c.g == g and c.j >= #items then
			close()
			c.g = nil
		end
	end
	return c
end
-- a row's columns as its section's mode lays them: { texts, w (those beside or under the name, the
-- others ""), nameRoom, nameH, numsBelow (the columns on a line under the name), under (the words
-- under the name: the row's own (it.under: words, never a column, so they never set a section's
-- mode), else Where's), underH, capH (a line of Small words) }
function UI.colRows(it, W)
	local g = it.colG
	local room = W - UI.ROW_LEAD - UI.ROW_TAIL
	local texts, w = {}, {}
	for j, x in ipairs(g.w) do
		local away = g.mode > 1 and j == g.under
		texts[j], w[j] = away and "" or (it.cols[j] or ""), away and 0 or x
	end
	local under = it.under or g.mode > 1 and g.under and it.cols[g.under] or ""
	local beside = g.mode == 3 and 0 or UI.colsWidth(w)
	local nameRoom = math.max(1, room - beside)
	local lay = { texts = texts, w = w, nameRoom = nameRoom, numsBelow = g.mode == 3, under = under, capH = UI.gauge("caption", "0", room) }
	lay.nameH = UI.gauge("row", it.name or "", nameRoom)
	lay.underH = under ~= "" and UI.gauge("caption", under, lay.numsBelow and room or nameRoom) or 0
	return lay
end
-- Lay a section title against the same right edge as its values. If the
-- title and labels collide, the title wraps above them, not behind them.
function UI.headSize(it, s, W, base)
	local face = it.note and "caption" or "caps"
	local text = it.note or it.heading:upper()
	local right = UI.measureText("caption", it.right, 0)
	if it.colG then
		local g = it.colG
		right = UI.colsWidth(g.w)
		if g.mode > 1 and g.under then right = right - g.w[g.under] - UI.COL_GAP end
		right = math.max(0, right - UI.COL_GAP)
	end
	local wide = math.max(1, W - 16)
	local title = UI.measureText(face, text, 0)
	s.headWidth = math.min(wide, title)
	local valueRoom = math.max(1, W - 8 - UI.ROW_TAIL)
	s.valueWidth = math.min(right, valueRoom)
	s.headLift = right > 0 and 8 + title + 8 > W - UI.ROW_TAIL - right
		and 4 + UI.measureText("caption", it.colG and "0" or it.right, valueRoom) or 0
	local high = UI.measureText(face, text, wide)
	return base + s.headLift + math.max(0, high - UI.measureText(face, "0", wide))
end
-- a frame's column font strings (f.colFs) set to texts at the widths w, right-aligned from the rows'
-- values' edge, each on y below the frame's top (or above its bottom); the leftmost's, or nil
function UI.setCols(f, texts, w, point, y)
	f.colFs = f.colFs or {}
	local x, left = UI.ROW_TAIL, nil
	for j = #(w or {}), 1, -1 do
		local fs = f.colFs[j]
		if not fs then
			fs = f:CreateFontString(nil, "OVERLAY", S.FONT.caption)
			fs:SetJustifyH("RIGHT")
			fs:SetWordWrap(false)
			f.colFs[j] = fs
		end
		fs:ClearAllPoints()
		if w[j] > 0 then
			fs:SetPoint(point, -x, y)
			fs:SetText(texts[j] or "")
			fs:Show()
			x, left = x + w[j] + UI.COL_GAP, fs
		else
			fs:SetText("")
			fs:Hide()
		end
	end
	for j = #(w or {}) + 1, #f.colFs do f.colFs[j]:Hide() end
	return left
end
-- A block: a non-stop item that is more than a line of words, drawn in a heading's frame: an item's
-- tooltip (it.tip: Core's block, Style.TipBlock) or, inside a container, the day's four bars (it.bars:
-- units by six hours on a 0 to 24 axis, each bar's count over it, an empty span a foot only).
UI.BARS_H = 104
function UI.tipHigh(it, W) return S.TipHeight(it.tip, W) + 6 end
function UI.paintBlock(h, it, s)
	h.block = h.block or { bars = {}, counts = {}, hours = {} }
	local k = h.block
	for _, set in ipairs({ k.counts, k.hours }) do
		for _, r in ipairs(set) do r:Hide() end
	end
	if k.tip then k.tip:Hide() end
	for _, bar in ipairs(k.bars) do
		bar.foot:Hide()
		bar.body:Hide()
		bar.top:Hide()
	end
	if k.box then k.box:Hide() end
	if not (it.tip or it.bars) then return end
	local W = UI.content:GetWidth()
	if it.tip then
		k.tip = k.tip or S.TipBlock(h)
		k.tip:Set(it.tip, 0, 0, W)
		return
	end
	k.box = k.box or S.Container(h)
	k.box:Set(0, 0, W, s.h - 6)
	local function words(set, i, face)
		local fs = set[i]
		if not fs then
			fs = h:CreateFontString(nil, "OVERLAY", face)
			set[i] = fs
		end
		fs:ClearAllPoints()
		fs:Show()
		return fs
	end
	local most = 1
	for _, n in ipairs(it.bars) do most = math.max(most, n) end
	local x0, x1, base, tall = 18, W - 18, s.h - 6 - 26, 44
	local wide = (x1 - x0) / #it.bars
	for i, n in ipairs(it.bars) do
		local bar = k.bars[i]
		if not bar then
			bar = { foot = h:CreateTexture(nil, "ARTWORK"), body = h:CreateTexture(nil, "ARTWORK"), top = h:CreateTexture(nil, "OVERLAY") }
			k.bars[i] = bar
		end
		local l, r = x0 + (i - 1) * wide + 3, x0 + i * wide - 3
		local high = math.floor(tall * n / most + 0.5)
		bar.foot:SetColorTexture(S.BRONZE[1] * 0.45, S.BRONZE[2] * 0.45, S.BRONZE[3] * 0.45, 1)
		bar.foot:ClearAllPoints()
		bar.foot:SetPoint("TOPLEFT", h, "TOPLEFT", l, -(base - 3))
		bar.foot:SetSize(r - l, 3)
		bar.foot:Show()
		bar.body:SetColorTexture(S.BRONZE[1] * 0.7, S.BRONZE[2] * 0.7, S.BRONZE[3] * 0.7, 1)
		bar.body:ClearAllPoints()
		bar.body:SetPoint("BOTTOMLEFT", h, "TOPLEFT", l, -base)
		bar.body:SetSize(r - l, math.max(1, high))
		bar.body:SetShown(high > 0)
		bar.top:SetColorTexture(S.BRONZE_LIT[1], S.BRONZE_LIT[2], S.BRONZE_LIT[3], 0.8)
		bar.top:ClearAllPoints()
		bar.top:SetPoint("BOTTOMLEFT", bar.body, "TOPLEFT", 0, -1)
		bar.top:SetSize(r - l, 1)
		bar.top:SetShown(high > 0)
		local count = words(k.counts, i, S.FONT.caption)
		count:SetJustifyH("CENTER")
		count:SetPoint("BOTTOM", h, "TOPLEFT", (l + r) / 2, -(base - high - 4))
		count:SetText(tostring(n))
		local lit = n == most and S.PARCHMENT or S.CAPTION
		count:SetTextColor(lit[1], lit[2], lit[3], lit[4] or 1)
	end
	for i = 0, #it.bars do
		local hour = words(k.hours, i + 1, S.FONT.caption)
		hour:SetJustifyH("CENTER")
		hour:SetPoint("TOP", h, "TOPLEFT", x0 + i * wide, -(base + 5))
		hour:SetText(tostring(i * 24 / #it.bars))
		hour:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], 0.6)
	end
end
-- one item given its frame: a heading or a note, else a row or a tile
function UI.paintItem(it, s, nh, nr)
	local y = -(s.top - UI.vscroll)
	if it.heading or it.note then
		local h = UI.headPool[nh] or makeHead(nh)
		UI.paintBlock(h, it, s)
		h.text:SetText(it.note or it.heading:upper())
		h.text:SetFontObject(it.note and S.FONT.caption or S.FONT.caps)
		h.text:SetWidth(s.headWidth or 0)
		h.text:SetPoint("BOTTOMLEFT", 8, 4 + (s.headLift or 0))
		h.right:SetText(it.colW and "" or it.right or "")
		h.right:SetWidth(s.valueWidth or 0)
		local tt, tw = it.cols or {}, it.colW
		if it.colG and it.colG.mode > 1 and it.colG.under then
			tt, tw = {}, {}
			for j, x in ipairs(it.colG.w) do tt[j], tw[j] = j == it.colG.under and "" or it.cols[j], j == it.colG.under and 0 or x end
		end
		local titles = UI.setCols(h, tt, tw, "BOTTOMRIGHT", 4)
		-- with no count the vine runs to the rows' edge; with one (or columns' titles), to a gap before it
		h.line:ClearAllPoints()
		h.line:SetPoint("LEFT", h.text, "RIGHT", 8, 0)
		if titles then h.line:SetPoint("RIGHT", titles, "LEFT", -8, 0)
		elseif (it.right or "") == "" then h.line:SetPoint("RIGHT", h, "RIGHT", 0, 0)
		else h.line:SetPoint("RIGHT", h.right, "LEFT", -8, 0) end
		h.line:SetShown(not it.note and s.headLift == 0)
		h:SetHeight(s.h)
		h:ClearAllPoints()
		h:SetPoint("TOPLEFT", UI.content, "TOPLEFT", 0, y)
		h:SetPoint("TOPRIGHT", UI.content, "TOPRIGHT", 0, y)
		h:Show()
		return
	end
	if it.fill then
		local fill = it.fill
		it.fill = nil
		fill(it)
		-- its words known now: a height other than the one laid lays the list again (UI.paint's end)
		if not (it.tile or it.box) and UI.rowSize(it, UI.content:GetWidth()) ~= s.h then UI.relayRows = true end
	end
	local b = UI.rowPool[nr] or makeRow(nr)
	b.item, b.stop, b.y = it, s.stop, -s.top
	b.line, b.col = s.line, s.col
	-- A link without a primary action still has its tooltip and Shift-click, not a button lamp.
	b:EnableMouse(s.stop ~= nil or it.link ~= nil)
	b:GetPushedTexture():SetAlpha(s.stop and 1 or 0)
	-- its form set only when it changes (a tile, a field, a passive fact, or an actionable row),
	-- its place only when it moved
	local isFact = UI.isFact(it) and not it.tile and not it.box and not it.colW
	local factKV = isFact and (it.right or "") ~= ""
	local lead = (it.tile or it.box or it.colW) and UI.ROW_LEAD or UI.rowLead(it)
	local form = it.tile and ("tile" .. UI.tileW) or it.box and "box" or it.colW and "cols"
		or factKV and (it.two and "factKVTwo" or "factKV")
		or isFact and (it.two and "factTwo" or (it.dim and "factDim" or "fact"))
		or it.two and "two" or "row"
	if b.form ~= form or b.lead ~= lead then
		b.form, b.lead, b.at = form, lead, nil
		local tile, box = it.tile and true or false, it.box and true or false
		local art = tile and UI.tileArt(b) or b.art
		for _, t in ipairs(art and art.all or {}) do t:SetShown(tile) end
		b.field:SetShown(box)
		b.icon:ClearAllPoints()
		b.name:ClearAllPoints()
		b.right:ClearAllPoints()
		-- a tile's name is Small, a passive key-value fact's label is Small (Style.FACT) with Body
		-- value, an actionable row's name is Body with Small right words
		local two, cols = not tile and not box and not it.colW and it.two and true or false, it.colW ~= nil
		b.name:SetFontObject((tile or factKV or (isFact and it.dim)) and S.FONT.caption or S.FONT.row)
		b.right:SetFontObject(factKV and S.FONT.row or S.FONT.caption)
		b.name:SetJustifyH(tile and "CENTER" or "LEFT")
		b.right:SetJustifyH(tile and "CENTER" or two and "LEFT" or "RIGHT")
		b.name:SetWordWrap(tile or two or cols)
		b.right:SetWordWrap(two)
		b.name:SetMaxLines(tile and 2 or (two or cols) and 0 or 1)
		b.right:SetMaxLines(two and 0 or 1)
		b.rule:SetShown(not tile and not box and not isFact)
		if tile then
			b:SetSize(UI.tileW, TILE.h)
			b.icon:SetPoint("CENTER", b, "TOP", 0, -(12 + TILE.icon / 2))
			b.chev:Hide()
			b.name:SetPoint("TOPLEFT", 6, -(12 + TILE.icon + 8))
			b.name:SetPoint("BOTTOMRIGHT", -6, 24)
			b.right:SetPoint("BOTTOMLEFT", 8, 8)
			b.right:SetPoint("BOTTOMRIGHT", -8, 8)
		elseif cols then
			-- the name from the top, wrapped short of the columns (UI.paintItem sets its right edge)
			b.icon:SetPoint("CENTER", b, "LEFT", 20, 0)
			b.name:SetPoint("TOPLEFT", UI.ROW_LEAD, -UI.ROW_PAD)
		elseif isFact and two then
			b.icon:SetPoint("CENTER", b, "LEFT", S.FACT.padX + S.FACT.iconSize / 2, 0)
			b.name:SetPoint("TOPLEFT", lead, -S.FACT.air)
			b.name:SetPoint("TOPRIGHT", -S.FACT.padX, -S.FACT.air)
			b.right:SetPoint("TOPLEFT", b.name, "BOTTOMLEFT", 0, -S.FACT.wrapGap)
			b.right:SetPoint("TOPRIGHT", b.name, "BOTTOMRIGHT", 0, -S.FACT.wrapGap)
		elseif isFact then
			b.icon:SetPoint("CENTER", b, "LEFT", S.FACT.padX + S.FACT.iconSize / 2, 0)
			b.right:SetPoint("RIGHT", -S.FACT.padX, S.Line(S.SIZE.row))
			if factKV then
				b.name:SetPoint("LEFT", lead, S.Line(S.SIZE.row, S.SIZE.caption))
				b.name:SetPoint("RIGHT", b.right, "LEFT", -S.FACT.gap, -S.Baseline(S.SIZE.row, S.SIZE.caption))
			else
				b.name:SetPoint("LEFT", lead, S.Line(S.SIZE.row))
				b.name:SetPoint("RIGHT", -S.FACT.padX, S.Line(S.SIZE.row))
			end
		elseif two then
			-- the name over the whole row, the words under it, both wrapped
			b.icon:SetPoint("CENTER", b, "LEFT", 20, 0)
			b.name:SetPoint("TOPLEFT", lead, -UI.ROW_PAD)
			b.name:SetPoint("TOPRIGHT", -UI.ROW_TAIL, -UI.ROW_PAD)
			b.right:SetPoint("TOPLEFT", b.name, "BOTTOMLEFT", 0, -UI.ROW_UNDER)
			b.right:SetPoint("TOPRIGHT", b.name, "BOTTOMRIGHT", 0, -UI.ROW_UNDER)
		else
			b.icon:SetPoint("CENTER", b, "LEFT", 20, 0)
			b.right:SetPoint("RIGHT", box and -36 or -28, S.Line(S.SIZE.row, S.SIZE.caption))
			if box then b.name:SetPoint("LEFT", 12, S.Line(S.SIZE.row))
			else b.name:SetPoint("LEFT", lead, S.Line(S.SIZE.row)) end
			b.name:SetPoint("RIGHT", b.right, "LEFT", -8, S.Baseline(S.SIZE.row, S.SIZE.caption))
		end
		b.shownDim, b.shownIcon, b.shownRightTone = nil, nil, nil -- its icon and tones are the form's
	end
	local at = (it.tile and s.x or 0) .. " " .. y
	if b.at ~= at then
		b.at = at
		b:ClearAllPoints()
		if it.tile then
			b:SetPoint("TOPLEFT", UI.content, "TOPLEFT", s.x, y)
		else
			b:SetPoint("TOPLEFT", UI.content, "TOPLEFT", 0, y)
			b:SetPoint("TOPRIGHT", UI.content, "TOPRIGHT", 0, y)
		end
	end
	-- the columns as the section's mode lays them (UI.colRows): beside the name's first line, or on a
	-- line under the name; Where under the name (or under the columns' line), wrapped
	if it.colG then
		local W = UI.content:GetWidth()
		local lay = UI.colRows(it, W)
		local colsY = lay.numsBelow and -(UI.ROW_PAD + lay.nameH + UI.ROW_UNDER) or -(UI.ROW_PAD + S.SIZE.row - S.SIZE.caption)
		UI.setCols(b, lay.texts, lay.w, "TOPRIGHT", colsY)
		b.name:SetPoint("TOPRIGHT", -(W - UI.ROW_LEAD - lay.nameRoom), -UI.ROW_PAD)
		b.right:ClearAllPoints()
		b.right:SetJustifyH("LEFT")
		b.right:SetWordWrap(true)
		b.right:SetMaxLines(0)
		local underY = -(UI.ROW_PAD + lay.nameH + UI.ROW_UNDER + (lay.numsBelow and lay.capH + UI.ROW_UNDER or 0))
		b.right:SetPoint("TOPLEFT", UI.ROW_LEAD, underY)
		b.right:SetPoint("TOPRIGHT", -(lay.numsBelow and UI.ROW_TAIL or (W - UI.ROW_LEAD - lay.nameRoom)), underY)
		b.under = lay.under
	else
		UI.setCols(b, {}, nil, "TOPRIGHT", 0)
		b.under = nil
	end
	if not it.tile then
		b:SetHeight(s.h)
		-- a door's chevron; a thing's inside is its Open with the mouse, never a chevron to aim at
		b.chev:SetShown(s.stop ~= nil and it.go ~= nil and not it.box and not UI.selects(it))
		b.rule:SetShown(not it.box and not UI.isFact(it) and not s.last) -- none on passive facts or a run's last row
		b.rule:Fit()
	end
	-- a row of one line, read across from its name to its value, is banded every other one of its
	-- run; passive facts, multi-line rows, tiles and fields never (Style.Band, Style.FACT)
	b.band:SetShown(not it.tile and not it.box and not UI.isFact(it) and not b.under and s.h <= ROW_H and s.nth ~= nil and s.nth % 2 == 0)
	UI.paintRow(b, it)
	-- Where's text under the name (a row of values' own words at its right are none)
	if b.under and b.shownRight ~= b.under then b.shownRight = b.under b.right:SetText(b.under) end
	-- no hover light on a row that is no stop (a fact read, never a button) or on the field (its rim)
	local still = (not s.stop or it.box) and true or false
	if b.noHover ~= still then
		b.noHover = still
		S.HoverRefresh(b)
	end
	UI.setLit(b, s.stop and (s.stop == UI.sel or s.stop == UI.overStop()))
	b:Show()
	if s.stop then UI.painted[s.stop] = b end
end

-- frames for the items in view and a view's height either side; the rest none
function UI.paint()
	local h = UI.viewH()
	local lo, hi = UI.vscroll - h, UI.vscroll + 2 * h
	UI.layTo(hi)
	local slots, items = UI.slots, UI.items
	wipe(UI.painted)
	UI.fade:SetShown(UI.vscroll < UI.most() - 1)
	-- the runs' containers in and near the view (the run still being laid as far as it is laid: past
	-- the view's height below it)
	UI.boxes = UI.boxes or {}
	local boxes = 0
	local open = UI.rowsLaid and UI.rowsLaid.run
	for _, run in ipairs(open and { open } or {}) do run.h = UI.rowsLaid.y - run.top end
	for _, list in ipairs({ UI.runs or {}, open and { open } or {} }) do
		for _, run in ipairs(list) do
			if run.top <= hi and run.top + run.h >= lo then
				boxes = boxes + 1
				UI.boxes[boxes] = UI.boxes[boxes] or S.Container(UI.content)
				UI.boxes[boxes]:Set(0, -(run.top - UI.vscroll), UI.content:GetWidth(), run.h)
			end
		end
	end
	for j = boxes + 1, #UI.boxes do UI.boxes[j]:Hide() end
	-- the first slot that may reach the window (slots are in order of their top)
	local a, z = 1, #slots
	while a < z do
		local m = math.floor((a + z) / 2)
		if slots[m].top + slots[m].h < lo then a = m + 1 else z = m end
	end
	local nr, nh = 0, 0
	for i = a, #slots do
		local s = slots[i]
		if s.top > hi then break end
		if s.top + s.h >= lo then
			local it = items[s.item]
			if it.heading or it.note then nh = nh + 1 else nr = nr + 1 end
			UI.paintItem(it, s, nh, nr)
		end
	end
	for i = nr + 1, #UI.rowPool do
		UI.rowPool[i]:Hide()
		UI.rowPool[i].stop, UI.rowPool[i].item = nil, nil
	end
	for i = nh + 1, #UI.headPool do UI.headPool[i]:Hide() end
	UI.content:SetHeight(h)
	if UI.relayRows then
		UI.relayRows = nil
		return UI.layRows()
	end
	if UI.added then
		UI.added = nil
		WC.RereadCursor(UI.content)
	end
	-- rows dealt anew under a still pointer (a scroll, a list laid again) fire no OnEnter
	UI.attachRowActions()
	local pointed = UI.pointerRow()
	UI.hover(pointed and pointed.stop)
	UI.rowTip(pointed)
end

-- the scroll set (kept within the list) and the rows painted for it
function UI.setScroll(v)
	UI.layTo((v or 0) + UI.viewH() + 1)
	v = math.min(UI.most(), math.max(0, v or 0))
	if v == UI.vscroll and next(UI.painted) then return end
	UI.vscroll = v
	UI.paint()
end
function UI.getScroll() return UI.vscroll end

local function visibleSlot(s, at)
	return s and s.top + s.h > at and s.top < at + UI.viewH()
end
function UI.padStop()
	if visibleSlot(UI.slotOf[UI.sel], UI.vscroll) then return UI.sel end
end
-- Reveal a chosen action. A row taller than the viewport stays at its
-- readable position instead of alternating between its two ends.
local function inView(i)
	local s = i and UI.slotOf[i]
	if not s then return end
	local h, at = UI.viewH(), UI.vscroll
	if s.h > h then
		if not visibleSlot(s, at) then UI.setScroll(s.top > at and s.top or s.top + s.h - h) end
		return
	end
	if s.top < at then UI.setScroll(s.top)
	elseif s.top + s.h > at + h then UI.setScroll(s.top + s.h - h) end
end

-- Only an available primary command owns a navigation stop. A caption, icon or
-- tooltip is content, not a command. here: the place shown's id, when the caller has it
function UI.rowAction(it, here)
	if UI.combatOff(it) then return false end
	if it.box then return Editor.canType() end
	if it.go then return it.go.kind == "link" or it.go.id ~= (here or nav:Top().place.id) end
	return it.command or (it.secure and not WC.InCombat())
end

-- the layout as numbers: each item's top, height and place (a heading's, a row's, a tile's on its
-- line), the stops in order, each line's stops (the d-pad's up and down), laid from the top as far as
-- asked (UI.rowsLaid: where it stands). Kept with its items while they live (UI.kept): a list made once
-- (the market's) comes back to its layout at a pop, as far as it was laid, never laid again (7,000
-- rows laid at every pop back to a Market list, 30 ms, 2026-12-09)
UI.kept = UI.kept or setmetatable({}, { __mode = "k" })
-- the layout's tables as the page reads them (UI.stops, UI.slots...) from lay state L
local function useLay(L)
	UI.rowsLaid = L
	UI.stops, UI.slots, UI.slotOf, UI.lines, UI.runs, UI.total, UI.tileW = L.stops, L.slots, L.slotOf, L.lines, L.runs, L.y, L.tileW
end
-- the layout laid on, an item at a time, until enough(L) says it is far enough or every item is laid
local function layOn(enough)
	local L = UI.rowsLaid
	if not L or L.done then return end
	local items, W = L.items, L.W
	-- its run (between headings, the field and the tiles) closed: its container's top and height
	local function close()
		local run = L.run
		if run then
			run.h = L.y - run.top
			L.runs[#L.runs + 1] = run
			L.lastRow.last = true
		end
		L.run = nil
	end
	while L.i < #items do
		if enough and enough(L) then
			UI.total = L.y
			return
		end
		L.i = L.i + 1
		local i, it = L.i, items[L.i]
		L.cols.to(i)
		local s = { item = i }
		if it.heading or it.note then
			close()
			if L.tileCol > 0 then L.y = L.y + TILE.h + TILE.gap L.tileCol = 0 end
			-- a heading that opens the list has nothing over it to stand apart from: its words level
			-- with the preview's top (at HEAD_H the rows began 23 under the map beside them)
			s.top, s.h = L.y, it.tip and UI.tipHigh(it, W) or it.bars and UI.BARS_H
				or UI.headSize(it, s, W, i == 1 and UI.HEAD_OPEN or HEAD_H)
			L.y = L.y + s.h
		else
			if UI.rowAction(it, L.here) then
				L.stops[#L.stops + 1] = i
				s.stop = #L.stops
			end
			if it.tile then
				close()
				if L.tileCol == 0 then L.line = L.line + 1 L.tileLine = L.line end
				s.top, s.h, s.x = L.y, TILE.h, L.tileCol * (L.tileW + TILE.gap)
				s.line, s.col = L.tileLine, L.tileCol + 1
				L.tileCol = L.tileCol + 1
				if L.tileCol >= L.perLine then L.y = L.y + TILE.h + TILE.gap L.tileCol = 0 end
			else
				if L.tileCol > 0 then L.y = L.y + TILE.h + TILE.gap L.tileCol = 0 end
				if s.stop then L.line = L.line + 1 end
				local fact = UI.isFact(it)
				if it.box or fact then close() elseif not L.run then L.run = { top = L.y, rows = 0 } end
				-- its place in its run, for the bands (passive facts stand outside containers and bands)
				if L.run then
					L.run.rows = L.run.rows + 1
					s.nth = L.run.rows
				end
				-- a row's height from its words (UI.rowSize); one whose words come at its paint (fill)
				-- as last measured, laid again once they come
				local filled = it.fill and it.key and UI.recall(UI.filled, it.key .. "\0" .. W)
				local rh = it.box and ROW_H or it.fill and (filled and math.floor(filled / 2) or ROW_H) or UI.rowSize(it, W)
				s.top, s.h, s.line, s.col = L.y, rh, L.line, 1
				L.y = L.y + rh
				if not it.box and not fact then L.lastRow = s end
			end
			if s.stop then
				L.slotOf[s.stop] = s
				local on = rawget(L.lines, s.line)
				if not on then on = {} rawset(L.lines, s.line, on) end
				on[#on + 1] = s
			end
		end
		L.slots[#L.slots + 1] = s
	end
	close()
	if L.tileCol > 0 then L.y = L.y + TILE.h + TILE.gap L.tileCol = 0 end
	L.done = true
	UI.total = L.y
end
-- laid past y (every item whose top is above it), to stop i, to the end
function UI.layTo(y) layOn(function(L) return L.y > y and L.tileCol == 0 end) end
function UI.layStop(i) layOn(function(L) return #L.stops >= i end) end
function UI.layAll() layOn(nil) end
-- a line's stops, laid to when first asked (the cursor's step down)
local LINE = { __index = function(_, l)
	local L = UI.rowsLaid
	if type(l) == "number" and l > L.line or (l == L.line and L.tileCol > 0) then
		layOn(function() return L.line > l and L.tileCol == 0 end)
		return rawget(L.lines, l)
	end
end }
-- the items laid out anew from the top, as far as the view and the scroll ask
local function layRows()
	UI.turn(UI.sizes)
	UI.turn(UI.filled)
	UI.turn(UI.textMeasures)
	local W = UI.content:GetWidth()
	-- the grid's edges are the containers' and the field's (it stood 6 inside them), its tiles sharing
	-- the whole width (whole-unit tiles left what was over at the right: Home's list stood further from
	-- its right edge than its left, the player, 2026-12-10)
	local perLine = math.max(1, math.min(TILE.most, math.floor((W + TILE.gap) / (TILE.min + TILE.gap))))
	local L = { items = UI.items, W = W, i = 0, y = 0, line = 0, tileCol = 0, tileLine = 0, perLine = perLine,
		tileW = (W - (perLine - 1) * TILE.gap) / perLine, here = nav:Top().place.id, fonts = UI.fonts(),
		combat = WC.InCombat(), cols = UI.layCols(UI.items, W), stops = {}, slots = {},
		slotOf = {}, lines = setmetatable({}, LINE), runs = {} }
	useLay(L)
	UI.kept[UI.items] = L
	UI.layTo(UI.vscroll + UI.viewH() + 1)
	UI.vscroll = math.min(UI.vscroll, UI.most())
	UI.paint()
end
UI.layRows = layRows -- a row's words that came at its paint lay the list again (UI.paint)

-- The rows of the things in keys made again in place (a record or a place of each since the page
-- was drawn): each row its words, icon and mark anew, the held order kept; the preview again when
-- the cursor's thing is among them; on the Map its pins. false when the place shown cannot be made
-- so (a thing's rows came or went, or the place is drawn only whole): the caller draws the page.
function UI.patch(keys)
	if not next(keys) then return true end
	local ent = nav:Top()
	local place = ent.place
	if place.kind == "chart" then return true end
	if place.kind == "map" then
		for _, it in ipairs(UI.mapSet or {}) do
			if it.e and keys[keyOf(it.e)] then
				it.placed = placeOf(it.e, place.map)
				Map.drawMapPlace(ent)
				break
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
		-- a thing's page (or a section of one): drawn again when it is the thing's own
		local owner = place.key or (place.arg or ""):match("^(.-)|")
		return not keys[owner or ""]
	end
	local buttons = {}
	for _, b in ipairs(UI.rowPool) do if b:IsShown() and b.item then buttons[b.item] = b end end
	-- the rows shown by their own key (every row of it: one thing may stand in two places) and by their
	-- entry's (one pass: a pass a key touched was 150 ms in one frame as Nearby showed right off a
	-- reload, tools/load_all.py, 2026-12-09)
	local byKey, byEntry = {}, {}
	for _, it in ipairs(UI.items) do
		if it.key then
			local same = byKey[it.key] or {}
			byKey[it.key], same[#same + 1] = same, it
		end
		if it.e then
			local of = byEntry[keyOf(it.e)] or {}
			byEntry[keyOf(it.e)], of[it.key] = of, it
		end
	end
	local cursor = UI.items[UI.stops[UI.sel] or 0]
	local redraw, relay = false, false
	for key in pairs(keys) do
		local e = Store.entryOf(key)
		local rows = e and List.rowsOf(nav:Top(), e)
		if rows == nil and e then return false end
		-- the rows it has shown and those it has now: the same keys, else the list is made again
		for k in pairs(byEntry[key] or {}) do if not (rows and rows[k]) then return false end end
		for k in pairs(rows or {}) do if not byKey[k] then return false end end
		for k, new in pairs(rows or {}) do
			for _, it in ipairs(byKey[k]) do
				if (not not UI.rowAction(it)) ~= (not not UI.rowAction(new)) then return false end
				local wasH, wasTwo = UI.rowSize(it, UI.content:GetWidth())
				-- (its key and its identity in the list stay: the words are new, the row the same)
				for f in pairs(it) do if f ~= "key" and f ~= "ident" then it[f] = nil end end
				for f, v in pairs(new) do it[f] = v end
				-- words that need another height or shape lay the list again
				local h, two = UI.rowSize(it, UI.content:GetWidth())
				if h ~= wasH or two ~= wasTwo then relay = true end
				local b = buttons[it]
				if b then
					UI.paintRow(b, it)
					if b == UI.tipRow then UI.rowTip(b) end
				end
				if it == cursor then redraw = true end
			end
		end
		if e then
			local said = rowSaying(e)
			if said ~= nil then rowSaid[key] = said end
		end
	end
	if relay then UI.layRows() end
	if redraw then drawPreview() end
	return true
end

-- Drawing ---------------------------------------------------------------------------------------
-- The page from the top entry: its model, the trail, the chips, the rows (or the bar while nothing
-- has arrived), the cursor where the entry says (on its thing by identity, else its row), and the
-- preview. A slide (UI.slide) when the depth changed.
UI.draws = UI.draws or 0
local function draw()
	if not (UI.page and UI.page:IsVisible()) then return end
	UI.draws = UI.draws + 1
	UI.resolveWanted = true
	local ent = nav:Top()
	L.W.at(ent)
	MK.priceVisit(ent.place)
	Item.retainWays(ent, ent.place)
	if ent.place.kind == "home" and ent.reorder and ent.order and ent.query == FX.query then FX.rerank() end
	local links
	local id = ent.place.kind == "thing" and tonumber(ent.place.key:match("^item:(%d+)$"))
	if id then
		local canOpen = Src.Companion().CanOpen
		links = { quote = MK.visit, buy = canOpen and canOpen("buy", id), sell = canOpen and canOpen("selling", id) }
	end
	local model = List.of(ent, links)
	ent.order, ent.query, ent.shownRows, ent.reorder = model.order, model.query, model.shownRows, nil
	ent.place.items = nil
	UI.model = model
	UI.items = model.items
	-- the page's one status (L): what it still waits on, its bar in the header band where its count is
	-- otherwise (a count while its things arrive would say a number not yet known); drawn again at each
	-- tick until nothing is
	local words, d, t, said = L.W.state()
	UI.waiting = words ~= nil
	if words then UI.status:Set(d, t, ("%s  %s"):format(words, said)) end
	UI.status:SetShown(UI.waiting)
	UI.arriving = UI.waiting or model.waiting or false
	L.W.log(UI.waiting)
	if WC.StartupMark and not UI.waiting then WC.StartupMark("Shown page settled", ent.place.id) end
	UI.listDirty = false
	-- (the faces' fonts, which the interface's may change live, set every row's height)
	local fonts = UI.fonts()
	local combat = WC.InCombat()
	UI.relay = model.items ~= UI.laid or UI.content:GetWidth() ~= UI.laidW or fonts ~= UI.laidFonts or combat ~= UI.laidCombat
	-- rowSaid: what each entry's rows say now in the place shown (the record handler compares what
	-- a record makes them say with this)
	-- the trail in the window's header band: Home its name alone, every place inside behind the back arrow
	UI.back:SetShown(nav:Depth() > 1 or nav:ReturnTo() ~= nil)
	drawTrail()
	drawChips(model)
	-- the body under the chips, Style.PANEL_PAD under them as they are under the page's top
	UI.body:ClearAllPoints()
	UI.body:SetPoint("TOPLEFT", 0, -(model.chips and UI.chipBar:GetHeight() + 2 * WELL_PAD or 0))
	UI.body:SetPoint("BOTTOMRIGHT")
	local onMap = ent.place.kind == "map"
	local onChart = ent.place.kind == "chart"
	local mode = onMap and "map" or onChart and "chart" or ent.place.kind == "home" and "home" or "list"
	if UI.wasMode ~= mode then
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
	if onMap or onChart then UI.layHeadVerbs(); drawTrail() end
	if onChart then
		UI.stops, UI.sel, UI.hoverAt = {}, 0, nil
		UI.rowTip(nil)
		for _, b in ipairs(UI.rowPool) do b:Hide() end
		for _, h in ipairs(UI.headPool) do h:Hide() end
		wipe(UI.painted)
		drawPreview()
		wipe(changed)
		wipe(touched)
		UI.drawnMap, UI.drawnX, UI.drawnY = player()
		UI.drawnW, UI.drawnH = UI.page:GetWidth(), UI.page:GetHeight()
		return
	end
	if onMap then
		UI.chart:Hide()
		UI.summary():Hide()
		UI.stops, UI.sel, UI.hoverAt = {}, 0, nil
		UI.rowTip(nil)
		for _, b in ipairs(UI.rowPool) do b:Hide() end
		for _, h in ipairs(UI.headPool) do h:Hide() end
		wipe(UI.painted)
		Map.drawMapPlace(ent)
		wipe(changed)
		wipe(touched)
		UI.drawnMap, UI.drawnX, UI.drawnY = player()
		UI.drawnW, UI.drawnH = UI.page:GetWidth(), UI.page:GetHeight()
		return
	end
	-- laid out again for other rows or another width; the same rows (a list made once, the market's)
	-- only painted again, and a pop back to them their layout as it was kept
	if UI.relay then
		local k = UI.kept[model.items]
		if k and k.W == UI.content:GetWidth() and k.fonts == fonts and k.combat == combat then
			useLay(k)
			UI.layTo(UI.vscroll + UI.viewH() + 1)
			UI.vscroll = math.min(UI.vscroll, UI.most())
			UI.paint()
		else
			layRows()
		end
		UI.laid, UI.laidW, UI.laidFonts, UI.laidCombat = model.items, UI.content:GetWidth(), fonts, combat
	else
		UI.paint()
	end
	-- Restore the same record in either mode. A new mouse list starts unselected.
	local mouse = WC.Mouse()
	UI.sel = 0
	if ent.cursor or not mouse then UI.layStop(math.max(1, ent.row or 1)) end
	if (ent.cursor or not mouse) and #UI.stops > 0 and ent.row ~= 0 then
		local want = math.max(1, math.min(ent.row or 1, #UI.stops))
		if ent.cursor then
			-- (its thing where it stood, else among the stops laid, else laid on to it)
			local at = UI.ident(want) == ent.cursor and want or nil
			local i = 1
			while not at do
				if i > #UI.stops then
					if UI.rowsLaid.done then break end
					UI.layStop(i)
				elseif UI.ident(i) == ent.cursor then at = i
				else i = i + 1 end
			end
			want = at or want
		end
		-- the mouse's selection is never a door, tile or command the cursor stood on
		if (ent.cursor or visibleSlot(UI.slotOf[want], UI.restoreScroll or UI.vscroll))
			and not UI.pointerLit(model.items[UI.stops[want]]) then
			UI.sel = want
			ent.row, ent.cursor = want, UI.ident(want)
		end
	end
	local pointed = UI.pointerRow()
	UI.hoverAt = pointed and pointed.stop
	local lit, over = UI.sel, UI.overStop()
	for stop, b in pairs(UI.painted) do UI.setLit(b, stop == lit or stop == over) end
	if UI.restoreScroll then
		UI.setScroll(UI.restoreScroll)
		UI.restoreScroll = nil
	end
	if not mouse and not visibleSlot(UI.slotOf[UI.sel], UI.vscroll) then inView(UI.sel) end
	drawPreview()
	wipe(changed)
	wipe(touched)
	UI.drawnMap, UI.drawnX, UI.drawnY = player()
	UI.drawnW, UI.drawnH = UI.page:GetWidth(), UI.page:GetHeight()
	-- (each entry's rows' words as rowSaying says them, from the rows just made: To do's a section
	-- each, in B.TODO's order; a thing's page's are its own)
	wipe(rowSaid)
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
		for _, t in ipairs(B.TODO) do if by[t.key] then words[#words + 1] = t.key .. "|" .. by[t.key] end end
		rowSaid[k] = table.concat(words, ";")
	end
end
draw = WC.Perf.Wrap("Compendium", draw)
C.BookRedraw = function() draw() end -- the window test draws after sizing the trail

-- whether a row's words (or the preview's) would read differently with the player at x, y: the
-- page is drawn again for a move only then (a step that changes no distance shown draws nothing)
function UI.wordsMoved(map, x, y)
	if map ~= UI.drawnMap then return true end
	for _, it in ipairs(UI.items) do
		if it.placed and it.map == map and not it.pending then
			if it.tile then
				local d = B.Distance(it.placed, x, y)
				if d and List.led(it, yards(d)) ~= it.right then return true end
			elseif it.e and List.led(it, whereWords(it.placed, x, y)) ~= it.right and it.right ~= "" then
				return true
			end
		end
	end
	local cur = UI.items[UI.stops[UI.sel] or 0]
	if cur and cur.e and cur.map == map and cur.placed and UI.previewWhere and whereWords(cur.placed, x, y, true, true) ~= UI.previewWhere then return true end
	return false
end

-- the player moved and nothing else changed: each row's distance said again in place, and the
-- preview (never the whole page made again: the walk's frames)
function UI.retext(map, x, y)
	-- every row's words go stale (cheap), and are made again as a row is painted: the painted ones
	-- now, one out of view when scrolled to (every row's distance made again at each move took 4 ms
	-- in the game, 2026-12-04, most of them rows out of view)
	UI.wordsAt = { map = map, x = x, y = y }
	for _, it in ipairs(UI.items) do
		if it.placed and it.map == map and not it.pending and (it.tile or (it.e and it.right ~= "")) then
			it.wordsStale = true
			if it.e then rowSaid[keyOf(it.e)] = nil end
		end
	end
	for _, b in ipairs(UI.rowPool) do if b:IsShown() and b.item then UI.paintRow(b, b.item) end end
	UI.drawShown()
	UI.drawnX, UI.drawnY = x, y
end
-- a row's words at the player's place as of the last move (UI.retext), made when it is painted
function UI.reword(it)
	it.wordsStale = nil
	local at = UI.wordsAt
	if not at then return end
	if it.tile then
		local d = B.Distance(it.placed, at.x, at.y)
		if d then it.right = List.led(it, yards(d)) end
	else
		it.right, it.dist = List.led(it, whereWords(it.placed, at.x, at.y)), B.Distance(it.placed, at.x, at.y)
	end
end

-- Include tooltip-only rows in pointer lookup, never in the stop list.
function UI.pointerRow() return WC.Pointed(UI.rowPool) end
-- A pooled row can change records without a pointer event. The tooltip
-- belongs to the pointed frame and its current link, not to its pool slot.
function UI.rowTip(row)
	local link = row and row.item and row.item.link
	local kind = link and (link.item and "item" or link.spell and "spell" or link.quest and "quest")
	local id = kind and link[kind]
	if UI.tipRow == row and UI.tipKind == kind and UI.tipID == id then return end
	if UI.tipRow and GameTooltip:IsOwned(UI.tipRow) then GameTooltip:Hide() end
	UI.tipRow, UI.tipKind, UI.tipID = kind and row, kind, id
	if not id then return end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	if kind == "item" then GameTooltip:SetItemByID(id)
	elseif kind == "spell" then GameTooltip:SetSpellByID(id)
	else GameTooltip:SetHyperlink(("quest:%d"):format(id)) end
	GameTooltip:Show()
end
-- With the mouse, a row whose click goes in or acts (a door, a tile, a command; never the search
-- field, whose rim is its light) takes the lamp while the pointer is on it, and the preview is its
-- own; only a record is selected.
function UI.pointerLit(it) return it and WC.Mouse() and not it.box and not UI.selects(it) or false end
-- the stop under the pointer that the lamp and the preview show, if it is such a row
function UI.overStop()
	local i = UI.hoverAt
	return i and UI.pointerLit(UI.items[UI.stops[i] or 0]) and i or nil
end
-- the stop the preview shows: the door or command under the pointer, else the selection
function UI.shownStop() return UI.overStop() or UI.sel end
-- The row under the pointer: its tooltip; a record only the faint hover light (Style.RowHover), a door
-- or command the lamp and the preview.
function UI.hover(i)
	UI.rowTip(rowOf(i))
	local was = UI.overStop()
	UI.hoverAt = i
	local now = UI.overStop()
	if now == was then return end
	local left, came = rowOf(was), rowOf(now)
	if left then UI.setLit(left, was == UI.sel) end
	if came then UI.setLit(came, true) end
	drawPreview()
end
-- A record opens from its preview. A door or a row with its own command acts on one click.
function UI.selects(it)
	if not it or it.command or it.box or it.tile or it.secure or it.zone then return false end
	return not it.go or it.go.record == true
end
function UI.choose(i)
	if i then UI.layStop(i) end
	if not i or i < 0 or i > #UI.stops then return end
	local was = rowOf(UI.sel)
	if was then UI.setLit(was, false) end
	UI.sel = i
	if not WC.Mouse() then inView(i) end
	local b = rowOf(i)
	if b then UI.setLit(b, true) end
	if UI.page and UI.page:IsVisible() and UI.page.host and UI.page.host.setAnchor then
		UI.page.host.setAnchor(10, b or UI.shift)
	end
	local ent = nav:Top()
	ent.cursor, ent.row = UI.ident(i), i
	drawPreview()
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
function UI.push(place, across)
	nav:Top().scroll = UI.vscroll
	local depth = nav:Depth()
	across = across or P.door(nav:Top().place, place) == "across"
	nav:Push(place, across and { across = true, path = P.pathOf(place) } or nil)
	Editor.done(true)
	UI.restoreScroll = nav:Depth() <= depth and nav:Top().scroll or 0
	if nav:Depth() <= depth then nav:Top().reorder = true end
	UI.slide(nav:Depth() > depth and 1 or -1)
	draw()
end
local function handBack()
	local from = nav.from
	nav:Reset()
	draw()
	from.back()
end
function UI.pop()
	if nav:ReturnTo() then return handBack() end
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
	ent.filter, ent.order, ent.cursor, ent.row = key, nil, nil, 1
	UI.vscroll = 0
	draw()
end
function UI.runCommand(it)
	if it.command == "filter" then return UI.setFilter(it.setFilter) end
	if it.command == "map" and it.placed then return UI.openSubjectMap(it.map, it) end
	if it.command == "refresh" and it.quote == MK.visit then return MK.priceVisit(nav:Top().place, true) end
end

function UI.cross(stop)
	if nav:Top().place.kind == "chart" then
		if MK.visit then MK.priceVisit(nav:Top().place, true); drawPreview() end
		return
	end
	if nav:Top().place.kind == "map" then
		if UI.mapChosen then UI.push(P.thing(keyOf(UI.mapChosen.e))) end
		return
	end
	stop = stop or UI.padStop()
	local it = UI.items[UI.stops[stop] or 0]
	if not it then return end
	if it.box then return Editor.type(rowOf(stop)) end
	if it.command then return UI.runCommand(it) end
	-- a link to another tab (the Counter's Sell on this item): that tab, this page beneath it
	if it.go and it.go.kind == "link" then
		local Comp = Src.Companion()
		if not Comp then return end
		local top = nav:Top().place
		return Comp.Open(it.go.open, it.go.arg, { key = "compendium:" .. top.id, tab = "Compendium", trail = { "Compendium", P.name(top) },
			back = function() if Comp.ShowTab then Comp.ShowTab("Compendium") end draw() end })
	end
	if it.go then UI.push(it.go) end
end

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
		return drawPreview()
	end
	local cur = UI.slotOf[UI.sel]
	if dy ~= 0 then
		local best, bd
		if cur then
			for _, s in ipairs(UI.lines[cur.line + dy] or {}) do
				local d = math.abs(s.col - cur.col)
				if not bd or d < bd then best, bd = s, d end
			end
		else
			-- While reading between actions, the first action in the
			-- direction of travel is the next possible cursor.
			-- (down: laid on until one comes; up: those above the view are laid already)
			local i = dy > 0 and 1 or #UI.stops
			while i >= 1 do
				if i > #UI.stops then UI.layStop(i) end
				local s = UI.slotOf[i]
				if not s then break end
				if dy > 0 and s.top + s.h > UI.vscroll or dy < 0 and s.top < UI.vscroll + UI.viewH() then best = s; break end
				i = i + dy
			end
		end
		UI.layTo(UI.vscroll + UI.viewH() + math.min(ROW_H, UI.viewH()) + 1)
		local at = math.max(0, math.min(UI.most(), UI.vscroll + dy * math.min(ROW_H, UI.viewH())))
		-- If both actions fit together, one press reveals the next without skipping any text.
		-- Across a longer passage, read toward it one row at a time.
		if best and (visibleSlot(best, UI.vscroll) or (visibleSlot(cur, UI.vscroll)
			and math.max(cur.top + cur.h, best.top + best.h) - math.min(cur.top, best.top) <= UI.viewH())) then
			return UI.choose(best.stop)
		end
		if at ~= UI.vscroll then
			if not visibleSlot(cur, at) and nav:Top().row ~= 0 then UI.choose(0) end
			UI.setScroll(at)
			-- Stop on a newly exposed action once all of it fits; never
			-- jump another screen over prose to reveal its far edge.
			if best and best.top >= at and best.top + best.h <= at + UI.viewH() then UI.choose(best.stop) end
		end
		return
	end
	for _, s in ipairs(cur and UI.lines[cur.line] or {}) do
		if s.col == cur.col + dx then return UI.choose(s.stop) end
	end
	if UI.model and UI.model.chips then return UI.turnChip(dx) end
	if UI.previewChartable then
		UI.previewMap = not UI.previewMap
		drawPreview()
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
			ent.range = (ent.range or 3) % #UI.CHART_RANGES + 1
			drawPreview()
		end)
	else
		if it then
			for _, verb in ipairs(UI.verbsOf(it, current)) do
				if verb.more then add(verb.label, verb.run) end
			end
		end
		local map = kind ~= "home" and Map.mapOf(ent)
		if map and C.Map(map) then add("Map", function()
			local place = P.map(ent)
			place.map, place.items = map, UI.items
			UI.push(place)
		end) end
		if UI.mini:IsShown() then heat() end
	end
	return entries
end
function UI.padMenu()
	local stop = UI.padStop()
	local it = UI.items[UI.stops[stop] or 0]
	local ident = UI.ident(stop)
	return UI.more(it, function()
		local at = UI.padStop()
		return UI.ident(at) == ident and UI.items[UI.stops[at] or 0]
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
		if c then return { e = c.e, map = nav:Top().place.map, placed = c.placed, name = nameOf(c.e) } end
		return nil
	end
	local it = UI.items[UI.stops[UI.padStop()] or 0]
	if it and it.e and it.map then return { e = it.e, map = it.map, placed = it.placed, name = nameOf(it.e) } end
	local top = nav:Top().place
	if top.kind == "thing" then
		local e = P.thingOf(top.key)
		local at = e and (e.maps[player() or 0] and player() or lastMap(e))
		if e and at then return { e = e, map = at, name = nameOf(e) } end
	end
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
-- what the box writes into: Home's search (FX.search), or a list's own (a profession's catalog: its
-- row's key, its words, and what takes them)
-- Search focuses a native EditBox. The optional keyboard is one way to type into it.
function Editor.canType() return not InCombatLockdown() end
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
	if not (b and b:IsVisible() and b.item and b.item.key == Editor.target.key) then Editor.done(true) end
end)
if firstLoad then Src.OnKeyboardClosed(function(served) if served == Editor.box then Editor.done(true) end end) end
-- circle at Home with words asked: the words cleared, Home's own rows back
function Editor.clear()
	local ent = nav:Top()
	if ent.place.set == "recipes" then ent.find = "" else FX.search("") end
	if UI.page and UI.page:IsVisible() then draw() end
end
-- cross (a click) on the search row b: the box over it, typing into target (Home's search when none)
function Editor.type(b)
	if not Editor.canType() or Editor.typing then return end
	local ent = nav:Top()
	Editor.target = ent.place.set == "recipes" and { key = b.item.key, get = function() return ent.find end,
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

-- A guide command is identified by both its subject and its current action (start or stop).

function UI.updateMapGuide()
	if not (WC.Mouse() and nav:Top().place.kind == "map") then return end
	local label = GD.label()
	UI.mapGuide:SetShown(label ~= nil)
	if label ~= UI.mapGuide.label then
		UI.mapGuide.label = label
		if label then UI.mapGuide:SetLabel(label) end
	end
end

-- Keep the selected location when its map opens, including places without a creature.
function UI.openSubjectMap(map, r)
	if not (map and C.Map(map)) then return end
	local place = P.map(nav:Top())
	place.map, place.items, place.fromPointer = map, UI.items, true
	if r then
		place.subject = { e = r.e, map = map, travel = r.travel, name = r.name, cols = r.cols, atlas = r.atlas, key = r.e and keyOf(r.e) or r.key,
			placed = r.placed or (r.e and placeOf(r.e, map)) }
	end
	UI.push(place)
end
-- Open, Guide me and Show on map keep the subject for which they were offered.
function UI.verbsOf(it, current, open)
	local out = {}
	if open then out[1] = { label = "Open", run = function() if current() then UI.cross(open) end end } end
	local words, key, held = GD.label()
	if words then
		out[#out + 1] = { label = words, run = function()
			local now, subject, active = GD.label()
			if current() and now == words and subject == key and active == held then GD.toggle() end
		end }
	end
	local map = it.map or it.zone
	if map and C.Map(map) then
		out[#out + 1] = { label = "Show on map", more = true, run = function()
			local r = current()
			if r then UI.openSubjectMap(map, r) end
		end }
	end
	return out
end
-- Right click selects the subject and opens its More menu.
function UI.rowMenu(b)
	local it, ent = b.item, nav:Top()
	if not it then return end
	if b.stop and b.stop ~= UI.sel and UI.selects(it) then UI.choose(b.stop) end
	local ident, map, id = UI.ident(b.stop), it.map or it.zone, it.e and keyOf(it.e)
	local function current()
		local r = b.item
		if UI.page:IsVisible() and WC.Mouse() and nav:Top() == ent and b:IsVisible() and r and UI.ident(b.stop) == ident
			and (r.map or r.zone) == map and (r.e and keyOf(r.e)) == id then return r end
	end
	UI.showMore(b, UI.more(it, current))
end
-- The selected thing's verbs, named buttons at the preview's foot (the preview raised over them):
-- laid again at every preview, a press acting only on the release over the same verb of the same
-- thing on the same page
local VERB_H, VERB_GAP = 28, 6
local function bindVerb(b)
	WC.KeptHook(b, "verbDown", b, "OnMouseDown", function(self, button) self.down = button == "LeftButton" and self.id or nil end)
	WC.KeptHook(b, "verbLeave", b, "OnLeave", function(self) self.down = nil end)
	b:SetScript("OnClick", function(self, button)
		local down = self.down
		self.down = nil
		if button == "LeftButton" and down and down == self.id and self.verb and WC.Mouse() then
			self.verb.run()
			if UI.page:IsVisible() then UI.drawShown() end
		end
	end)
end
function UI.layVerbs()
	if not UI.verbDock then return end
	local dock = UI.verbDock
	local ent = nav:Top()
	local kind = ent.place.kind
	-- a door or command under the pointer is shown with none: its click is its act
	local stop = not UI.overStop() and UI.sel
	local it = WC.Mouse() and kind ~= "map" and kind ~= "chart" and stop and UI.items[UI.stops[stop] or 0]
	local verbs = {}
	if it then
		local ident = UI.ident(stop)
		local function current()
			local r = UI.items[UI.stops[stop] or 0]
			if UI.page:IsVisible() and WC.Mouse() and nav:Top() == ent and UI.sel == stop and r and UI.ident(stop) == ident then return r end
		end
		verbs = UI.verbsOf(it, current, it.go and stop)
	end
	local W = math.max(1, UI.homeRoom and UI.preview:GetWidth() or UI.shift:GetWidth() - 2 * WELL_PAD)
	local x, y = 0, 0
	for i, v in ipairs(verbs) do
		local b = UI.verbButtons[i]
		if not b then
			b = S.Button(dock)
			WC.MarkIgnored(b)
			bindVerb(b)
			UI.verbButtons[i] = b
		end
		b.verb, b.id = v, ("%s|%s|%s|%s"):format(tostring(ent.place.id), tostring(stop or "page"), tostring(it and UI.ident(stop) or ent.place.key), v.label)
		if b.id ~= b.laid then b.down, b.laid = nil, b.id end
		b:SetLabel(v.label, v.also)
		if x > 0 and x + b:GetWidth() > W then x, y = 0, y + VERB_H + VERB_GAP end
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", dock, "TOPLEFT", x, -y)
		b:Show()
		x = x + b:GetWidth() + VERB_GAP
	end
	for i = #verbs + 1, #UI.verbButtons do UI.verbButtons[i]:Hide() end
	local h = #verbs > 0 and y + VERB_H + WELL_PAD or 0
	dock:SetHeight(math.max(1, h))
	dock:SetShown(h > 0)
	dock:ClearAllPoints()
	if UI.homeRoom then
		UI.preview:SetPoint("BOTTOMRIGHT", -WELL_PAD, WELL_PAD + h)
		dock:SetPoint("TOPLEFT", UI.preview, "BOTTOMLEFT", 0, -4)
		dock:SetPoint("TOPRIGHT", UI.preview, "BOTTOMRIGHT", 0, -4)
	else
		dock:SetPoint("BOTTOMLEFT", UI.shift, "BOTTOMLEFT", WELL_PAD, WELL_PAD)
		dock:SetPoint("BOTTOMRIGHT", UI.shift, "BOTTOMRIGHT", -WELL_PAD, WELL_PAD)
		UI.scroll:SetPoint("BOTTOMRIGHT", UI.shift, "BOTTOMLEFT", UI.shift:GetWidth() - WELL_PAD, WELL_PAD + h)
	end
end
function UI.pageMap()
	local sub = UI.previewSubject
	if sub and sub.map then return sub.map, sub end
end
-- Page-level mouse verbs at the right end of the header band (docs/ui-style.md §1, §6,
-- matching ToolMouse.lua's HeadVerbs): Guide me (on a thing page with no sub-thing selected),
-- Map, Show/Hide heat, and Prices/Map view toggle.
function UI.layHeadVerbs()
	UI.headButtons = UI.headButtons or {}
	local ent = nav:Top()
	local kind = ent and ent.place.kind
	local verbs = {}
	if WC.Mouse() and kind and kind ~= "map" and kind ~= "chart" then
		local function samePage() return UI.page and UI.page:IsVisible() and WC.Mouse() and nav:Top() == ent end
		local map, sub = UI.pageMap()
		if map and C.Map(map) then
			verbs[#verbs + 1] = { label = "Map", run = function()
				if samePage() then UI.openSubjectMap(map, sub) end
			end }
		end
		if UI.mini:IsShown() and UI.previewSubject and E.heatKey ~= nil then
			local on = UI.heat
			verbs[#verbs + 1] = { label = on and "Hide heat" or "Show heat", also = "Show heat", run = function()
				if samePage() and E.heatKey ~= nil and UI.heat == on then Map.toggleHeat() end
			end }
		end
		if UI.previewChartable then
			local onMap = UI.previewMap
			verbs[#verbs + 1] = { label = onMap and "Prices" or "Map view", also = "Map view", run = function()
				if samePage() and UI.previewChartable and UI.previewMap == onMap then UI.previewMap = not onMap end
			end }
		end
		local selected = not UI.overStop() and UI.sel and UI.sel > 0
		if kind == "thing" and not selected then
			local words, key, held = GD.label()
			if words then
				verbs[#verbs + 1] = { label = words, also = "Stop guide", run = function()
					local now, subject, active = GD.label()
					if samePage() and now == words and subject == key and active == held then GD.toggle() end
				end }
			end
		end
	end
	local x = 0
	for i, v in ipairs(verbs) do
		local b = UI.headButtons[i]
		if not b then
			b = S.Button(UI.trail)
			WC.MarkIgnored(b)
			bindVerb(b)
			UI.headButtons[i] = b
		end
		b.verb, b.id = v, ("head|%s|%s"):format(tostring(ent and ent.place.id), v.label)
		if b.id ~= b.laid then b.down, b.laid = nil, b.id end
		b:SetLabel(v.label, v.also)
		b:ClearAllPoints()
		b:SetPoint("RIGHT", UI.trail, "RIGHT", -(S.HEAD_END + x), 0)
		b:Show()
		x = x + b:GetWidth() + VERB_GAP
	end
	for i = #verbs + 1, #UI.headButtons do UI.headButtons[i]:Hide() end
	UI.headVerbsW = x > 0 and x + VERB_GAP or 0
	return UI.headVerbsW
end
function UI.makeMouseControls()
	-- the selected thing's verbs under the preview (UI.layVerbs)
	UI.verbDock = CreateFrame("Frame", nil, UI.shift)
	UI.verbDock:Hide()
	UI.verbButtons = {}
	UI.headButtons = {}
	-- search-box clear glyph inside Home's / profession's search field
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
	-- Keep the secure click target off the scroll rows and page: clip under UIParent
	-- with a combat state driver, positioned in screen coordinates like ToolMouse's macro surfaces.
	local clip=CreateFrame("Frame",nil,UIParent)
	clip:SetClipsChildren(true)
	clip:EnableMouse(false)
	local b=CreateFrame("Button",nil,clip,"SecureActionButtonTemplate,SecureHandlerStateTemplate")
	UI.rowPress, UI.rowPressClip = b, clip
	b:SetAttribute("type1","macro"); b:SetAttribute("useOnKeyDown",false); b:RegisterForClicks("LeftButtonUp")
	b:SetAttribute("_onstate-fight", [[if newstate == "combat" then self:SetAttribute("macrotext1", nil); self:Hide() end]])
	if RegisterStateDriver then RegisterStateDriver(b,"fight","[combat] combat; free") end
	b:Hide(); WC.MarkIgnored(b)
	-- it lies over its row and takes the pointer: the row's faint hover is drawn on it
	S.RowHover(b)
	b:EnableMouseWheel(true)
	b:SetPushedTexture([[Interface\Buttons\WHITE8X8]])
	b:GetPushedTexture():SetVertexColor(0,0,0,0.35)
end
local function bindMouseControls()
	UI.clearFind:SetScript("OnClick", function()
		if Editor.typing then Editor.box:SetText("") else Editor.clear() end
	end)
	local b, clip = UI.rowPress, UI.rowPressClip
	b:SetScript("OnMouseWheel",function(_,d) UI.scroll:GetScript("OnMouseWheel")(UI.scroll,d) end)
	local function command(self)
		local row=self.targetRow
		if not InCombatLockdown() and not WC.InCombat() and WC.Mouse() and self:IsVisible() and row and row.item and row.item.secure
			and UI.painted[row.stop]==row then return nav:Top(), row.item.secure end
	end
	local function positionRowPress()
		if InCombatLockdown() then return end
		local row=b.targetRow
		if not (row and not WC.InCombat() and WC.Mouse() and UI.page and UI.page:IsVisible() and row:IsVisible() and row.item and row.item.secure and UI.painted[row.stop]==row) then
			b.origin=nil; b:Hide(); return
		end
		if UI.scroll.GetRect and row.GetRect then
			local sx,sy,sw,sh=UI.scroll:GetRect()
			local rx,ry,rw,rh=row:GetRect()
			if not (sx and rx) or ry+rh<=sy or ry>=sy+sh then b.origin=nil; b:Hide(); return end
			local k=UI.scroll:GetEffectiveScale()/UIParent:GetEffectiveScale()
			local z,layer=row:GetFrameLevel()+4,UI.scroll:GetFrameStrata()
			if sx~=b.sx or sy~=b.sy or sw~=b.sw or sh~=b.sh or rx~=b.rx or ry~=b.ry or rw~=b.rw or rh~=b.rh or k~=b.k or z~=b.z or layer~=b.layer then
				b.origin=nil
				b.sx,b.sy,b.sw,b.sh,b.rx,b.ry,b.rw,b.rh,b.k,b.z,b.layer=sx,sy,sw,sh,rx,ry,rw,rh,k,z,layer
				clip:SetScale(k); clip:SetFrameStrata(layer); clip:SetFrameLevel(z)
				clip:ClearAllPoints(); clip:SetPoint("BOTTOMLEFT",UIParent,"BOTTOMLEFT",sx,sy); clip:SetSize(sw,sh)
				b:ClearAllPoints(); b:SetPoint("BOTTOMLEFT",clip,"BOTTOMLEFT",rx-sx,ry-sy); b:SetSize(rw,rh)
			end
		end
		b:Show()
	end
	UI.positionRowPress=positionRowPress
	b:SetScript("OnMouseDown",function(self,btn) if btn=="LeftButton" then self.origin,self.cmd=command(self) end end)
	b:SetScript("OnEnter",function(self) if self.targetRow then UI.hover(self.targetRow.stop) end end)
	b:SetScript("OnLeave",function(self) self.origin=nil; UI.hover(nil) end)
	b:SetScript("OnHide",function(self) self.origin=nil end)
	b:SetScript("OnUpdate",positionRowPress)
	WC.KeptHook(UI, "scrollHide", UI.scroll, "OnHide",function() b.origin=nil; if not InCombatLockdown() then b:Hide() end end)
	WC.KeptHook(UI, "rowPreClick", b, "PreClick",function(self)
		if InCombatLockdown() then return end
		positionRowPress()
		local ent,cmd=command(self)
		self:SetAttribute("macrotext1",ent and ent==self.origin and cmd==self.cmd and cmd or nil)
		self.origin=nil
	end)
	WC.KeptHook(UI, "rowPostClick", b, "PostClick",function(self) if not InCombatLockdown() then self:SetAttribute("macrotext1",nil) end end)
end
function UI.attachRowActions()
	local field,action
	if WC.Mouse() then
		for _,b in pairs(UI.painted) do
			if b.item.box and b.item.asked then field=b elseif b.item.secure then action=b end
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
	if InCombatLockdown() then return end
	local press=UI.rowPress
	if action then
		if press.targetRow~=action then press.origin=nil; press.targetRow=action end
		UI.positionRowPress()
	else
		press.origin=nil; press.targetRow=nil; press:Hide()
	end
end

-- the page's frames: the trail in the window's header band (p.host.head, as the tool pages' header:
-- the shared service indicators, the back arrow, the crumbs, the place's name in the title face,
-- the count at the right), the
-- chips' strip at the well's top on a List with a filter, and the body: the rows column on the dark
-- stone, the preview beside it on the light (Home's rows wider, for its tiles; a page too narrow
-- for a map worth reading beside them has the rows alone). Its keys are said by the window's one
-- legend (pad.prompts).
local function build(p)
	UI.page = p
	S.PageRock(p)
	UI.trail = p.host.head
	UI.indicators = S.HeadIndicators(UI.trail, function()
		UI.trailKey = nil
		if nav:Depth() > 0 then UI.drawTrail() end
	end)
	UI.back = CreateFrame("Button", nil, UI.trail)
	UI.back:SetSize(24, 24)
	UI.back:SetPoint("LEFT", UI.trail, "LEFT", PAD + UI.indicators:Room() - 6, 0)
	local lt = UI.back:CreateTexture(nil, "ARTWORK")
	lt:SetSize(24, 24)
	lt:SetPoint("LEFT")
	-- the name of where back goes, when the trail does not show it (drawBack)
	UI.backText = UI.back:CreateFontString(nil, "OVERLAY", S.FONT.caption)
	UI.backText:SetPoint("LEFT", lt, "RIGHT", 2, S.HeadLine(S.SIZE.caption))
	UI.backText:SetWordWrap(false)
	UI.backText:Hide()
	lt:SetAtlas("common-icon-backarrow")
	lt:SetVertexColor(S.BRONZE_LIT[1], S.BRONZE_LIT[2], S.BRONZE_LIT[3])
	S.Hover(UI.back)
	UI.count = UI.trail:CreateFontString(nil, "OVERLAY", S.FONT.row)
	UI.count:SetJustifyH("RIGHT")
	UI.count:SetWordWrap(false)
	UI.count:SetPoint("RIGHT", UI.trail, "RIGHT", -S.HEAD_END, S.HeadLine(S.SIZE.row))
	-- the page's one status, in the count's place while the page waits (draw)
	UI.status = S.Progress(UI.trail)
	UI.status:SetWidth(STATUS_W)
	UI.status:SetPoint("RIGHT", UI.trail, "RIGHT", -S.HEAD_END, 0)
	UI.status:Hide()
	UI.measure = UI.trail:CreateFontString(nil, "OVERLAY", S.FONT.title)
	UI.measure:Hide()
	-- the trail's crumbs (Style.Trail): an earlier one pops back to its place, a path's place not on the
	-- stack opens across
	UI.trailCrumbs = S.Trail(UI.trail, function(c)
		if c.back then UI.handBack() elseif c.at then UI.popTo(c.at) elseif c.place then UI.push(c.place, true) end
	end)
	UI.crumbs = UI.trailCrumbs.buttons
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
	UI.scroll = CreateFrame("ScrollFrame", nil, UI.shift)
	UI.content = CreateFrame("Frame", nil, UI.scroll)
	UI.content:SetSize(1, 1)
	UI.scroll:SetScrollChild(UI.content)
	UI.scroll:EnableMouseWheel(true)
	-- rows running on under the list's foot fade into it (at Medium Home's tiles were cut through
	-- with no sign of more)
	UI.fade = CreateFrame("Frame", nil, UI.scroll) -- the scroll's own: gone with it (the Map)
	UI.fade:SetPoint("BOTTOMLEFT", UI.scroll, "BOTTOMLEFT")
	UI.fade:SetPoint("BOTTOMRIGHT", UI.scroll, "BOTTOMRIGHT")
	UI.fade:SetHeight(24)
	UI.fade:SetFrameLevel(UI.scroll:GetFrameLevel() + 10)
	UI.fade.art = UI.fade:CreateTexture(nil, "OVERLAY")
	UI.fade.art:SetTexture([[Interface\Common\ShadowOverlay-Bottom]])
	UI.fade.art:SetAllPoints()
	UI.preview = CreateFrame("Frame", nil, UI.shift)
	-- its lines never run on past the well's foot (at Small they stood over the legend)
	UI.preview:SetClipsChildren(true)
	for i = 1, 8 do
		local f = UI.preview:CreateFontString(nil, "OVERLAY", S.FONT.caption)
		f:SetJustifyH("LEFT")
		f:SetWordWrap(true)
		f:Hide()
		UI.facts[i] = f
	end
	-- an item's prices over time, in the preview's place or across the page (the Chart)
	UI.chart = WC.Chart(UI.preview)
	UI.chart:SetPoint("TOPLEFT", 2, -2)
	UI.chart:Hide()
	UI.chartHouse = S.Button(UI.chart)
	UI.chartRange = S.Button(UI.chart)
	UI.chartRefresh = S.Button(UI.chart)
	UI.chartRefresh:SetPoint("BOTTOMRIGHT", UI.chart, "TOPRIGHT", -16, 2)
	WC.MarkIgnored(UI.chartRefresh)
	-- Button art extends 16 beyond each hit area; leave 4 between the painted ends.
	UI.chartHouse:SetPoint("BOTTOMLEFT", UI.chart, "TOPLEFT", 16, 2)
	UI.chartRange:SetPoint("LEFT", UI.chartHouse, "RIGHT", 36, 0)
	-- the preview's map, in a bark rim
	UI.mini = CreateFrame("Button", nil, UI.preview)
	UI.mini:SetPoint("TOPLEFT", 2, -2)
	UI.mini:Hide()
	UI.view = CreateFrame("Frame", nil, UI.mini)
	UI.view:SetAllPoints()
	UI.view:SetClipsChildren(true)
	UI.canvas = CreateFrame("Frame", nil, UI.view)
	UI.canvas:SetSize(1, 1)
	local artFrame = CreateFrame("Frame", nil, UI.canvas)
	artFrame:SetAllPoints()
	UI.art = C.MapArt.New(artFrame)
	UI.fog = CreateFrame("Frame", nil, UI.canvas)
	UI.fog:SetAllPoints()
	UI.fog:SetFrameLevel(artFrame:GetFrameLevel() + 1)
	UI.shapes = CreateFrame("Frame", nil, UI.canvas)
	UI.shapes:SetPoint("TOPLEFT")
	UI.shapes:SetSize(1, 1)
	UI.shapes:SetFrameLevel(artFrame:GetFrameLevel() + 2)
	UI.marks = CreateFrame("Frame", nil, UI.canvas)
	UI.marks:SetAllPoints()
	-- Strictly above UI.shapes + max shape rank (open = 4) so outlines never paint over stationary pins
	UI.marks:SetFrameLevel(UI.shapes:GetFrameLevel() + 5)
	UI.arrow = UI.marks:CreateTexture(nil, "OVERLAY", nil, 7)
	if R.Atlas("UI-WorldMapArrow") then UI.arrow:SetAtlas("UI-WorldMapArrow") else UI.arrow:SetTexture([[Interface\Minimap\MinimapArrow]]) end
	UI.arrow:SetSize(ARROW, ARROW)
	UI.ring = UI.marks:CreateTexture(nil, "OVERLAY", nil, 3)
	UI.ring:SetTexture([[Interface\Minimap\MiniMap-TrackingBorder]])
	UI.ring:Hide()
	local pulse = UI.ring:CreateAnimationGroup()
	local a1 = pulse:CreateAnimation("Alpha")
	a1:SetFromAlpha(1)
	a1:SetToAlpha(0.35)
	a1:SetDuration(0.12)
	a1:SetOrder(1)
	local a2 = pulse:CreateAnimation("Alpha")
	a2:SetFromAlpha(0.35)
	a2:SetToAlpha(1)
	a2:SetDuration(0.18)
	a2:SetOrder(2)
	UI.ring.pulse = pulse
	local rim = CreateFrame("Frame", nil, UI.mini)
	rim:SetAllPoints()
	rim:SetFrameLevel(UI.marks:GetFrameLevel() + 2)
	S.BarkRim(rim, -3, -3, -3, -3)
	-- what the map still works out for the thing shown (Map.drawWorking, BookMap.lua), at its foot
	UI.working = S.Progress(UI.mini)
	UI.working:SetPoint("BOTTOMLEFT", 8, 8)
	UI.working:SetPoint("BOTTOMRIGHT", -8, 8)
	UI.working:SetFrameLevel(rim:GetFrameLevel() + 1)
	UI.working:Hide()
	WC.MarkIgnored(UI.mini)
	UI.mapTools = CreateFrame("Frame", nil, UI.preview)
	UI.mapTools:SetPoint("BOTTOMLEFT", 4, 0)
	UI.mapTools:SetPoint("BOTTOMRIGHT", -4, 0)
	UI.mapTools:SetHeight(28)
	UI.mapTools:Hide()
	UI.mapOptions = S.Button(UI.mapTools)
	local options = UI.mapOptions
	options:SetPoint("LEFT")
	WC.MarkIgnored(options)
	options:SetLabel("More")
	UI.mapHeat = S.Button(UI.mapTools)
	UI.mapHeat:SetPoint("LEFT", options, "RIGHT", 8, 0)
	WC.MarkIgnored(UI.mapHeat)
	UI.mapGuide = S.Button(UI.mapTools)
	UI.mapGuide:SetPoint("RIGHT")
	WC.MarkIgnored(UI.mapGuide)
	UI.makeMouseControls()
	UI.mini:EnableMouse(true)
	UI.mini:EnableMouseWheel(true)
	UI.mini:RegisterForDrag("LeftButton")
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
	WC.KeptEvents("HarvestChecklist/QuestLog", "QUEST_LOG_UPDATE", function()
		if not (UI.page and UI.page:IsVisible()) then return end
		for _, it in ipairs(UI.items) do
			if (it.e and B.QuestsAt(it.e)) or (it.key and it.key:find("^quest:")) then return UI.soon() end
		end
		if nav:Top().place.kind == "thing" then UI.soon() end
	end)
end
function UI.aimChanged() if UI.page and UI.page:IsVisible() then UI.listDirty = true end end
if firstLoad then WC.Aim.OnChange(function() UI.aimChanged() end) end

-- the tests open a place as a step does: Home, then the List of a door or a filter
C.BookModes = {}
C.BookModes[1] = { set = "nearby", filter = "all" }
for _, k in ipairs(B.KINDS) do C.BookModes[#C.BookModes + 1] = { set = "nearby", filter = k.key } end
C.BookModes[#C.BookModes + 1] = { set = "todo", filter = "all" }
for _, t in ipairs(B.TODO) do C.BookModes[#C.BookModes + 1] = { set = "todo", filter = t.key } end
C.BookModes[#C.BookModes + 1] = { set = "zones" }
C.BookModes[#C.BookModes + 1] = { set = "market", filter = "all" }
C.BookModes[#C.BookModes + 1] = { set = "market", filter = "sold" }
C.BookModes[#C.BookModes + 1] = { set = "market", filter = "every" }
C.BookModes[#C.BookModes + 1] = { set = "haul", filter = "all" }
C.BookModes[#C.BookModes + 1] = { set = "haul", filter = "ever" }
C.BookModes[#C.BookModes + 1] = { home = true }
-- A link enters a drawable place. Back at that boundary returns to its caller.
function C.OpenPlace(from, place)
	nav:Reset()
	if place then nav:Push(place) end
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
function C.BookList()
	local p = nav:Top().place
	return p.set or p.kind
end
function C.BookHolds(e) return B.Holds(e, nav:Top().filter or "all") end
function C.BookTodoFilter() return nav:Top().filter or "all" end
C.BookLevel = function() return nav:Depth() - 1 end
-- a row's words as painting makes them (a row out of view keeps stale words until painted)
function C.BookWords(it) if it.wordsStale then UI.reword(it) end return it.right end

-- Where the page's time goes, by part (WC.Perf spans: python -I tools/guard.py tools/perf.py names them)
do
	local W = WC.Perf.Wrap
	layRows, drawPreview = W("Compendium rows", layRows), W("Compendium preview", drawPreview)
	drawTrail, drawChips = W("Compendium trail", drawTrail), W("Compendium chips", drawChips)
	UI.retext, UI.wordsMoved, UI.choose = W("Compendium retext", UI.retext), W("Compendium words moved", UI.wordsMoved), W("Compendium choose", UI.choose)
	UI.paint = W("Compendium paint", UI.paint)
end
UI.drawTrail, UI.handBack = drawTrail, handBack

function UI.bindPage(p)
	bindMouseControls()
	for _, row in ipairs(UI.rowPool) do bindRow(row) end
	for _, button in ipairs(UI.verbButtons) do bindVerb(button) end
	for _, button in ipairs(UI.headButtons or {}) do bindVerb(button) end
	UI.back:SetScript("OnClick", function() UI.pop() end)
	UI.back:SetScript("OnEnter", function(self)
		local name = nav:BackName(P.name)
		if not name then return end
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText(name)
		GameTooltip:Show()
	end)
	UI.back:SetScript("OnLeave", function() GameTooltip:Hide() end)
	UI.scroll:SetScript("OnMouseWheel", function(_, delta)
		UI.setScroll(UI.vscroll - delta * 30)
	end)
	UI.chartRefresh:SetScript("OnClick", function()
		local ent = nav:Top()
		if WC.Mouse() and ent.place.kind == "chart" and MK.visit and MK.visit.place == ent.place then
			MK.priceVisit(ent.place, true); drawPreview()
		end
	end)
	function UI.chartFilters(ent)
		UI.chartHouse:SetLabel("House: " .. (ent.place.house or MK.house() or "Unknown"))
		UI.chartRange:SetLabel("Range: " .. UI.CHART_RANGES[ent.range or 3][2])
		local q = MK.visit
		UI.chartRefresh:SetShown(q ~= nil)
		UI.chartRefresh:SetLabel("Refresh")
		UI.chartRefresh:SetEnabled(q and not q.wait or false)
		local room = UI.chart:GetWidth() - (q and UI.chartRefresh:GetWidth()+36 or 0)
		local separate = UI.chartHouse:GetWidth() + UI.chartRange:GetWidth() + 68 <= room
		UI.chartRange:SetShown(separate)
		if not separate then UI.chartHouse:SetLabel("Filters") end
	end
	for _, button in ipairs({ UI.chartHouse, UI.chartRange }) do
		WC.MarkIgnored(button)
		button:SetScript("OnClick", function(self)
			local ent = nav:Top()
			if not WC.Mouse() or ent.place.kind ~= "chart" then return end
			local both = not UI.chartRange:IsShown()
			local function pick(house, value)
				if ent ~= nav:Top() or not WC.Mouse() or not UI.chart:IsVisible() then return end
				if house then ent.place.house, ent.read = value, nil else ent.range = value end
				drawPreview()
			end
			if WC.InCombat() and WC.ShowMenu then
				local list = {}
				if self == UI.chartHouse then
					for _, h in ipairs(MK.houses()) do
						list[#list + 1] = { h, function() pick(true, h) end }
					end
				end
				if both or self == UI.chartRange then
					for i, span in ipairs(UI.CHART_RANGES) do
						list[#list + 1] = { span[2], function() pick(false, i) end }
					end
				end
				return #list > 0 and WC.ShowMenu(list, self)
			end
			MenuUtil.CreateContextMenu(self, function(_, menu)
				if self == UI.chartHouse then
					if both then menu:CreateTitle("House") end
					for _, h in ipairs(MK.houses()) do
						menu:CreateRadio(h, function(value) return (ent.place.house or MK.house()) == value end,
							function(value) pick(true, value) end, h)
					end
				end
				if both or self == UI.chartRange then
					if both then menu:CreateTitle("Range") end
					for i, span in ipairs(UI.CHART_RANGES) do
						menu:CreateRadio(span[2], function(value) return (ent.range or 3) == value end,
							function(value) pick(false, value) end, i)
					end
				end
			end)
		end)
	end
	UI.mapOptions:SetScript("OnClick", function(self) UI.showMore(self, UI.more()) end)
	UI.mapHeat:SetScript("OnClick", Map.toggleHeat)
	WC.KeptHook(UI, "guideDown", UI.mapGuide, "OnMouseDown", function(self, button)
		if button == "LeftButton" then self.key, self.held = GD.intent() end
	end)
	WC.KeptHook(UI, "guideLeave", UI.mapGuide, "OnLeave", function(self) self.key = nil end)
	UI.mapGuide:SetScript("OnClick", function(self)
		local key, held = GD.intent()
		if key and self.key == key and self.held == held then GD.toggle(); UI.updateMapGuide() end
		self.key = nil
	end)
	UI.mini:SetScript("OnEnter", function(self)
		if WC.Mouse() and nav:Top().place.kind == "map" then self:SetScript("OnUpdate", MP.update); MP.update() end
	end)
	UI.mini:SetScript("OnLeave", function(self)
		MP.down = nil
		MP.clear()
		if not MP.drag then self:SetScript("OnUpdate", nil) end
	end)
	UI.mini:SetScript("OnHide", MP.stop)
	UI.mini:SetScript("OnMouseWheel", function(_, delta)
		local s, x, y = E.cur, MP.point()
		if not (WC.Mouse() and UI.shownOn and x and s and nav:Top().place.kind == "map") or MP.drag then return end
		local wx, wy = MP.world(x, y)
		local fit = E.fit(s.m, s.layer, s.VW, s.VH)
		local px = math.max(fit, math.min(math.max(fit, 16 * s.layer.layerWidth / s.m.w), s.px * 2 ^ (delta / 3)))
		MP.camera(x, y, wx, wy, px)
	end)
	UI.mini:SetScript("OnMouseDown", function(_, button)
		if button ~= "LeftButton" or nav:Top().place.kind ~= "map" then return end
		local x, y = MP.point()
		MP.down, MP.ent, MP.x = MP.hits(x, y), nav:Top(), nil
		MP.hover(x, y)
	end)
	UI.mini:SetScript("OnDragStart", function(self)
		local x, y = MP.point()
		if not (x and UI.shownOn and nav:Top().place.kind == "map") then return end
		MP.clear()
		MP.down = nil
		local wx, wy = MP.world(x, y)
		MP.drag = { ent = nav:Top(), wx = wx, wy = wy }
		self:SetScript("OnUpdate", MP.update)
	end)
	UI.mini:SetScript("OnDragStop", function(self)
		if MP.drag then MP.update(); MP.stop(self) end
		if self:IsMouseOver() then self:SetScript("OnUpdate", MP.update) end
	end)
	UI.mini:SetScript("OnDoubleClick", function(_, button)
		if button ~= "LeftButton" or not WC.Mouse() or nav:Top().place.kind ~= "map" then return end
		local hits = MP.hits(MP.point())
		if #hits == 1 and nav:Top().cursor == hits[1].id then UI.push(P.thing(hits[1].id)) end
	end)
	UI.mini:SetScript("OnMouseUp", function(self, button)
		if not WC.Mouse() or nav:Top().place.kind ~= "map" then return end
		if button == "RightButton" then return UI.showMore(self, UI.more()) end
		if button ~= "LeftButton" then return end
		local down, ent = MP.down, MP.ent
		MP.down, MP.x = nil, nil
		if not down or MP.drag or ent ~= nav:Top() then return end
		local hits = MP.hits(MP.point())
		if MP.same(down, hits) then MP.click(ent, hits) end
	end)
	-- the layout at every size (the design, section 6: rows = clamp(width x 0.55, 240, 340), the
	-- preview the rest, its map the preview's width and the panel's height less its lines' room: a window onto the map's art at the art's own scale both ways, never the art stretched).
	-- Home's rows hold its tiles, so its preview is the narrower side (UI.homeSplit); where there is
	-- no room for one, the rows across the page and no preview (the design, 9.1)
	local function lay()
		local W, H = UI.shift:GetWidth(), UI.shift:GetHeight()
		if W < 10 or H < 10 then return end
		local home = nav:Top().place.kind == "home"
		local LW = home and UI.homeSplit(W) or split(W)
		local kind = nav:Top().place.kind
		-- Fit at least the View hit area and expand icon. If they do not
		-- fit together, give that sliver back to the list; expand lives in the header.
		if WC.Mouse() and kind ~= "map" and kind ~= "chart" and W-LW-S.SEAM-2*WELL_PAD < 70 then LW=W end
		local beside = LW < W
		UI.homeRoom = beside
		-- the two columns, each a well with its contents Style.PANEL_PAD in from every edge
		UI.light:SetShown(beside)
		UI.preview:SetShown(beside)
		UI.dark:ClearAllPoints()
		UI.dark:SetPoint("TOPLEFT")
		UI.dark:SetPoint("BOTTOMRIGHT", UI.shift, "BOTTOMLEFT", LW, 0)
		UI.light:ClearAllPoints()
		UI.light:SetPoint("TOPLEFT", LW + S.SEAM, 0)
		UI.light:SetPoint("BOTTOMRIGHT")
		UI.scroll:ClearAllPoints()
		UI.scroll:SetPoint("TOPLEFT", WELL_PAD, -WELL_PAD)
		UI.scroll:SetPoint("BOTTOMRIGHT", UI.shift, "BOTTOMLEFT", LW - WELL_PAD, WELL_PAD)
		UI.content:SetWidth(LW - 2 * WELL_PAD)
		UI.preview:ClearAllPoints()
		UI.preview:SetPoint("TOPLEFT", LW + S.SEAM + WELL_PAD, -WELL_PAD)
		UI.preview:SetPoint("BOTTOMRIGHT", -WELL_PAD, WELL_PAD)
		local PW = W - LW - S.SEAM - 2 * WELL_PAD
		-- The map art is 3 wide by 2 high: never taller than its natural 3:2 proportion
		-- (a taller frame shows a whole zone between bands of bare stone). previewContents()
		-- fits the map into the exact room left above the actual measured summary/lines.
		local MW = math.max(1, PW - 4)
		UI.mapMax = math.max(1, math.floor(MW * 2 / 3))
		UI.mini:SetSize(MW, math.min(UI.mapMax, math.max(1, math.floor((H - 2 * WELL_PAD) / 2))))
		local chartMouse = nav:Top().place.kind == "chart" and WC.Mouse()
		UI.chartHouse:SetShown(chartMouse)
		UI.chartRange:SetShown(chartMouse)
		UI.chartRefresh:SetShown(chartMouse and MK.visit ~= nil)
		UI.chart:SetPoint("TOPLEFT", 2, chartMouse and -34 or -2)
		UI.chart:SetSize(UI.mini:GetWidth(), UI.mini:GetHeight())
		if nav:Top().place.kind == "chart" then
			UI.light:Show()
			UI.preview:Show()
			UI.light:ClearAllPoints()
			UI.light:SetAllPoints()
			UI.preview:ClearAllPoints()
			UI.preview:SetPoint("TOPLEFT", WELL_PAD, -WELL_PAD)
			UI.preview:SetPoint("BOTTOMRIGHT", -WELL_PAD, WELL_PAD)
			UI.chart:SetSize(math.max(1, W - 2 * WELL_PAD - 4), math.max(1, H - 2 * WELL_PAD - 40 - (chartMouse and 32 or 0)))
			if chartMouse then UI.chartFilters(nav:Top()) end
		end
		if nav:Top().place.kind == "map" then
			-- the Map: the light stone across the page, the map over it, a two-line band at its foot
			UI.light:ClearAllPoints()
			UI.light:SetAllPoints()
			UI.preview:ClearAllPoints()
			UI.preview:SetPoint("TOPLEFT", WELL_PAD, -WELL_PAD)
			UI.preview:SetPoint("BOTTOMRIGHT", -WELL_PAD, WELL_PAD)
			UI.mini:SetSize(math.max(1, W - 2 * WELL_PAD - 4), math.max(1, H - 2 * WELL_PAD - 40 - (WC.Mouse() and 32 or 0)))
		end
		E.cur = nil
	end
	UI.shift:SetScript("OnSizeChanged", function()
		lay()
		UI.listDirty = true
	end)
	UI.lay = lay

	local hadPad = p.pad ~= nil
	p.pad = {
		move = function(dx, dy) UI.move(dx, dy) end,
		menu = UI.padMenu,
		crossDown = function()
			UI.armedMacro = nil
			local cur = nav:Top().place.kind ~= "map" and UI.items[UI.stops[UI.padStop()] or 0]
			if cur and UI.combatOff(cur) then return nil end
			local macro = padMacro()
			if macro then
				UI.armedMacro = macro
				return "armed"
			end
			UI.cross()
			return "plain"
		end,
		crossUp = function()
			local macro = UI.armedMacro
			UI.armedMacro = nil
			if not macro or WC.InCombat() or InCombatLockdown() then return nil end
			if padMacro() ~= macro then return nil end
			return { macro = macro }
		end,
		cancelHold = function() UI.armedMacro = nil end,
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
			if nav:Top().place.kind == "map" then
				if UI.mapChosen then out[1] = { "PAD1", nameOf(UI.mapChosen.e) } end
				out[#out + 1] = { "PAD2", nav:BackName(P.name) }
				return out
			end
			if nav:Top().place.kind == "chart" then
				out[1] = { "PAD2", nav:BackName(P.name) }
				if MK.visit and not MK.visit.wait then out[#out+1] = { "PAD1", "Refresh" } end
				out[#out+1] = { "DIRPADHORIZONTAL", "Time" }
				out[#out+1] = { "DIRPADVERTICAL", nav:Top().place.house or MK.house() or "House" }
				return out
			end
			local it = UI.items[UI.stops[UI.padStop()] or 0]
			if it and it.secure then
				out[1] = { "PAD1", it.name }
			elseif it and (it.command or it.box) then
				if not it.box or Editor.canType() then out[1] = { "PAD1", it.actWords or "Open" } end
			elseif it and it.go then out[1] = { "PAD1", P.name(it.go) } end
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
	-- while shown: the arrow and the map's framing as the player moves and turns (E.follow); the page again when a record of what it
	-- shows came, the player's map changed, a row's distance would read differently, places it waits
	-- on were found, or the page was sized; the work in the background's slice (UI.pageWork)
	UI.since = UI.since or 0
	-- the page's share of the background (the Compendium's job): the map's jobs first while the shown
	-- thing's shape or heat map is made (the player looks at them: after a reload the heat waited 50 s
	-- behind the tiers and the readers, tools/load_all.py --thing, 2026-12-09), else every other turn
	-- (its tiers, open edge), else after the rest (a reader busy every frame left the shown creature's
	-- tiers none: Bounty Hunter Kolark's page never drew them in Orgrimmar, 2026-12-05), after the
	-- shown thing's layers (Map.layWork: what is made drawn, a few ms; behind the heat's jobs a restored
	-- shape waited 1.3 s, 2026-12-09); then
	-- each reader's slice (L: the one owner of what is arriving; those the shown place waits on first,
	-- the rest after: the search's index built behind it starved Market's Most sold), the fog's margin, and the stale
	-- places a draw asked for (resolveWanted). What it brought the page draws at its next tick: places
	-- found patch their rows, anything else the list anew, a heat map made its preview
	Store.watch(function() return nav:Top() end, function() return p:IsVisible() end, function()
		local first = Store.firstRank()
		local heatFirst = first and (first <= Store.RANK.view or Store.frameNo % 2 == 0)
		Map.layWork()
		if heatFirst and Store.heatWork() then UI.heated = true end
		-- what the shown place waits on first: a reader pending for it
		local top = nav:Top()
		for pass = 1, 2 do
			for _, r in ipairs(L.R) do
				if r.work and (pass == 1) == (r.pending(top) and true or false) and r.work(top) then
					if r == L.places then UI.solved = true else UI.listDirty = true end
				end
			end
		end
		Map.fogMore()
		if UI.resolveWanted then
			UI.resolveWanted = false
			UI.solved = Store.resolve() or UI.solved
		end
		if not heatFirst and Store.heatWork() then UI.heated = true end
	end)
	p:SetScript("OnUpdate", WC.Perf.Wrap("Compendium tick", function(_, elapsed)
		-- its work queued in the background while it is shown (a job's error drops it from the queue)
		Store.wake()
		setCircle()
		E.follow()
		Map.drawArrow()
		if UI.heated then
			UI.heated = false
			UI.drawShown()
		end
		-- (after the redraw a job's end brought, which asks the job after it: never a frame with none)
		Map.drawWorking()
		UI.since = UI.since + elapsed
		if UI.arriving and not Store.finding() then UI.since = 0.5 end
		if UI.since < 0.5 then return end
		UI.since = 0
		UI.updateMapGuide()
		UI.resolveWanted = true
		local map, x, y = player()
		local moved = x and (x ~= UI.drawnX or y ~= UI.drawnY) and UI.wordsMoved(map, x, y)
		if UI.listDirty or map ~= UI.drawnMap or UI.arriving or p:GetWidth() ~= UI.drawnW or p:GetHeight() ~= UI.drawnH then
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
		UI.armedMacro = nil
		if not p:IsShown() and p.host and p.host.clearAnchor then p.host.clearAnchor() end
		MK.visit = nil
		UI.hoverAt = nil
		UI.rowTip(nil)
		L.W.reset()
		Editor.done(true)
		Store.wake()
	end)
	WC.KeptHook(UI, "pageShow", p, "OnShow", function()
		if p.host and p.host.setAnchor then p.host.setAnchor(10, rowOf(UI.sel) or UI.shift) end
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
	bus:On("INPUT_MODE", function() if p:IsVisible() then MP.stop(UI.mini); UI.lay(); draw() end end)
	bus:On("COMBAT_CHANGED", function(inCombat)
		if inCombat then Editor.done(true) end
		wipe(UI.kept)
		if p:IsVisible() then
			UI.listDirty = true
			draw()
		end
	end)
	for _, msg in ipairs({ "MARKET_SCAN", "AH_BOUGHT", "AUCTION_POSTED" }) do bus:On(msg, again) end
	UI.changes = UI.changes or CreateFrame("Frame")
	local changes = UI.changes
	changes:RegisterEvent("AUCTION_HOUSE_SHOW")
	changes:RegisterEvent("AUCTION_HOUSE_CLOSED")
	changes:RegisterEvent("BAG_UPDATE_DELAYED")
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
