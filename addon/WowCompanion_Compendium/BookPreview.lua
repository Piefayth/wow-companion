-- The upper picture is sized only by layout. Captions and Summary share the
-- space below it. A full-page chart or map owns its own controls and footer.
local Compendium = WowCompanionCompendium
local C, S = HarvestChecklist, WC.Style
local B, R, Src, Layers = C.Book, C.Game, C.Sources, C.BookLayers
local Fmt, Store, MK, Rows = C.BookFormat, C.BookStore, C.BookMarket, Compendium.BookList
local P, Item, Entity, Loot = C.BookPlaces, C.BookItemModel, C.BookEntityModel, C.BookLootModel
local Map, GD = Compendium.BookMap, Compendium.BookGuide
local Preview = WC.Kept("WowCompanionCompendium/BookPreview")
Compendium.BookPreview = Preview
local host = Preview.host
local st = Preview._ or { facts = {}, peekLines = {}, peekIcons = {}, peekBands = {} }
Preview._ = st
local function top() return host and host.top() end
local function getReader() return host and host.getReader() end
local function getModel() return host and host.getModel() end
local placeOf, nameOf, zoneName, player = Store.placeOf, Fmt.nameOf, Fmt.zoneName, Fmt.player
local yards, money, join, plural = Fmt.yards, Fmt.money, Fmt.join, Fmt.plural
local levels, whereWords, gapsOf, says = Fmt.levels, Fmt.whereWords, Fmt.gapsOf, Fmt.says
local WELL_PAD = S.PANEL_PAD -- a well's contents from its every edge
local MAP_INSET = 2 -- Map.frame() and chart sit 2 units inside preview for their Style.BarkRim
local REACTION = { "hated", "hostile", "unfriendly", "neutral", "friendly", "honored", "revered", "exalted" }

local CONTROL = S.HEAD_H + S.CLEAR -- one button and the gap to the picture
local MAP_FOOT = 2 * S.SIZE.row + WELL_PAD -- map captions

local function presentation(e, map, placed)
	local opts = { heat = Map.isHeat() and placed and not placed.observations and #placed.spots==0, fused = placed and placed.packed,
		drawn = Map.drawnFor(e, map) }
	if opts.fused then
		local view = Layers.peekFused(e, map)
		local here,x,y = player()
		if view and here == map and x then opts.coverage, opts.detail = C.Fused.Coverage(view,x,y) end
	end
	return placed, opts
end
local function factLines(it, subject)
	local out, where = {}
	local e = subject and subject.e or it and it.e
	local map, placed = subject and subject.map, subject and subject.placed
	local pmap, px, py = player()
	if it and it.tile then
		if e and it.unchecked then
			local d = pmap == it.map and B.Distance(it.placed, px, py)
			local label = it.partial and "Nearest unchecked so far" or "Nearest unchecked"
			out[#out + 1] = ("%s: %s%s"):format(label, nameOf(e), d and (", " .. yards(d)) or "")
			out[#out + 1] = ("? %s"):format(C.BookIndex.check(it.pick))
		elseif e then
			local d = pmap == it.map and B.Distance(it.placed, px, py)
			local label = it.partial and "Nearest so far" or "Nearest"
			out[#out + 1] = ("%s: %s, %s"):format(label, nameOf(e), d and yards(d) or it.right)
		elseif it.noMap then
			out[#out + 1] = "No map known"
		elseif it.noPos then
			out[#out + 1] = "Position unavailable"
		elseif it.partial == "failed" then
			out[#out + 1] = "Records incomplete"
		elseif it.right == "unchecked" then
			out[#out + 1] = "None checked here yet"
			out[#out + 1] = ("? %s"):format(C.BookIndex.check(it.pick))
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
	if it and it.partial then
		out[#out + 1] = S.GREY .. (it.partial == "failed" and "Nearest so far · records incomplete|r" or "Nearest so far · records still loading|r")
	end
	local opts
	placed, opts = presentation(e, map, placed)
	if e.referenceOnly then out[#out+1] = C.Claims.REFERENCE
	elseif e.unseen and C.Ready() then out[#out + 1] = S.GREY .. "Others only|r"
	elseif placed and placed.claimed then out[#out + 1] = S.GREY .. "Place: others'|r"
	elseif map then
		local n = #Store.othersAt(e, map)
		if n > 0 then out[#out + 1] = ("%sOthers: %s|r"):format(S.GREY, plural(n, "place", "places")) end
	end
	local word = B.Word(e)
	-- a creature's level and kills follow below; avoid emitting them twice via says()
	local about = word == "creature" and join(", ", Fmt.titleOf(e), Fmt.CLASS[e.class or ""]) or says(e, word)
	if about ~= "" then out[#out + 1] = about end
	if it.why then out[#out + 1] = it.why end
	if map and map == pmap then
		where = not subject.pending and whereWords(placed, px, py, true, true) or nil
		out[#out + 1] = subject.pending and "Finding where it stands" or where
	elseif map then
		out[#out + 1] = ("In %s"):format(zoneName(map))
	else
		out[#out + 1] = Fmt.context(e) or "Place not recorded"
	end
	if e.npc then
		local reaction = REACTION[e.reaction or 0]
		local status = join(", ", reaction and (reaction:sub(1, 1):upper() .. reaction:sub(2)) or nil, levels(e))
		if status ~= "" then out[#out + 1] = status end
		if e.kills > 0 then out[#out + 1] = ("Killed %s"):format(S.Count(e.kills)) end
		local worth, included, coin, _, missing = Loot.killWorth(e.npc)
		if worth then out[#out+1] = "Kill worth " .. money(worth) end
		if missing and missing > 0 then out[#out+1] = ("%d unpriced"):format(missing) end
		for _, s in ipairs(included or {}) do
			out[#out+1] = "Incl. " .. s.label .. (s.worth and " " .. money(s.worth) or " unpriced")
		end
		if coin and coin > 0 then out[#out+1] = "Mean coin " .. money(coin) end
	end
	local heat = Entity.heatRow(e, map, placed, opts)
	if heat then out[#out + 1] = heat[1] .. ": " .. heat[2] end
	for _, td in ipairs(it.todoWords or {}) do out[#out + 1] = ("? %s"):format(td.words) end
	if not it.todoWords then
		for _, g in ipairs(gapsOf(e)) do out[#out + 1] = ("? %s"):format(g.words) end
	end
	return out, where
end
-- the item the preview is about: the Chart's, the row's (an item row), else the page's (an item's)
local function previewItem(it, top)
	if top.place.kind == "chart" then return top.place.item end
	if it and it.e then return nil end
	if it and (it.item or (it.link and it.link.item)) then return it.item or it.link.item end
	if top.place.kind == "thing" then return tonumber(top.place.key:match("^item:(%d+)$")) end
end
Preview.CHART_RANGES = { { 86400, "a day" }, { 7 * 86400, "a week" }, { 14 * 86400, "14 days" }, { 30 * 86400, "a month" }, { nil, "all" } }
local function readWords(r)
	if r.live then return ("Listing buyout at %s: %s"):format(date("%b %d, %H:%M:%S", r.t) or "", money(r.low)) end
	return ("%s    cheapest %s    %s"):format(date("%b %d, %H:%M", r.t) or "", money(r.low),
		r.gone > 0 and ("%d left by then"):format(r.gone) or "none seen leaving")
end
local function readTip(owner, r)
	if not r then
		if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
		return
	end
	GameTooltip:SetOwner(owner, "ANCHOR_CURSOR")
	GameTooltip:SetText(readWords(r))
	GameTooltip:Show()
end
-- the Chart's band: the read under its cursor, then the range's statistics
local function chartLines(ent, f)
	local out = {}
	local priced = {}
	for _, r in ipairs(f.reads) do if r.low then priced[#priced + 1] = r end end
	ent.read = math.max(1, math.min(ent.read or #priced, #priced))
	local r = not WC.Mouse() and priced[ent.read]
	if r then out[#out + 1] = readWords(r) end
	local span = Preview.CHART_RANGES[ent.range or 3]
	local from = span[1] and time() - span[1] or 0
	local lows = {}
	for _, x in ipairs(priced) do if not x.live and x.t >= from then lows[#lows + 1] = x.low end end
	table.sort(lows)
	if #lows > 0 then
		out[#out + 1] = ("%s: middle %s    low %s    high %s    %s"):format(span[2], money(lows[math.floor((#lows - 1) / 2) + 1]), money(lows[1]),
			money(lows[#lows]), plural(#lows, "read", "reads"))
	end
	return out, r, priced
end
local function zoneFactRows(map)
	local rows = {}
	local share = C.WalkedShare(map)
	if share then
		rows[1] = { "Walked", ("%d%%"):format(math.floor(share * 100 + 0.5)), share, sample = "100%" }
		local model = getModel()
		for _, f in ipairs(map == player() and model and model.homeFacts or {}) do rows[#rows + 1] = f end
	end
	return rows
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
-- (st.peekLines: every word shown, the recipe's name first).
local PEEK_LEAST = 90 -- the least a fact's value is given beside its cost
local function hidePeek()
	S.HideUnused(st.peekLines, 0)
	for i = 1, st.peekIcons.used or 0 do S.Icon(st.preview, st.peekIcons[i], nil) end
	st.peekIcons.used = 0
	S.HideUnused(st.peekBands, 0)
	if st.peekBox then st.peekBox:Hide() end
	if st.peekRule then st.peekRule:Hide() end
end
function Preview.drawPeek(peek, y)
	local PADX, GAP, ICON, COL, AIR, ROW_ICON = 8, 10, 32, 12, 5, 18
	local P = st.preview
	local W = P:GetWidth() - 8
	local x0, right = 4 + PADX, 4 + W - PADX
	local room = math.max(1, right - x0)
	local floor = -(P:GetHeight() - 4)
	hidePeek()
	local used, icons, bands = 0, 0, 0
	-- a line of words: its face, colour, top left (or top right, by right edge), its width (0: its own,
	-- one line) and whether it may wrap; -> its height
	local function words(face, text, colour, x, topY, w, wraps, point)
		used = used + 1
		local f = st.peekLines[used]
		if not f then
			f = P:CreateFontString(nil, "OVERLAY", S.FONT[face])
			st.peekLines[used] = f
		end
		f:SetFontObject(S.FONT[face])
		f:SetJustifyH(point == "TOPRIGHT" and "RIGHT" or "LEFT")
		f:SetWordWrap(wraps and true or false)
		f:SetMaxLines(wraps and 0 or 1)
		f:SetWidth(w)
		f:SetText(text)
		f:SetTextColor(colour[1], colour[2], colour[3], colour[4] or 1)
		f:ClearAllPoints()
		f:SetPoint(point or "TOPLEFT", P, "TOPLEFT", x, topY)
		f:Show()
		return wraps and Rows.measureText(face, text, w) or Rows.measureText(face, "0", 0)
	end
	local function picture(icon, cx, cy, box)
		icons = icons + 1
		local t = st.peekIcons[icons] or P:CreateTexture(nil, "ARTWORK")
		st.peekIcons[icons] = t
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
		y = y - words("caption", peek.presence, Rows.UNSEEN, x0, y, room, true) - GAP
	end
	-- the facts: one label column, the values beside it, their costs at the right edge
	local labelW = 0
	for _, f in ipairs(peek.facts) do
		if f.label then labelW = math.max(labelW, Rows.measureText("caption", f.label, 0)) end
	end
	local vx = x0 + labelW + COL
	local vroom = math.max(1, right - vx)
	local edge = right - PADX -- every sum's right edge: the facts' costs and the table's
	for i, f in ipairs(peek.facts) do
		if f.label and i > 1 then y = y - 4 end
		local face = f.quiet and "caption" or "row"
		local costW = f.cost and Rows.measureText("row", f.cost, 0) or 0
		local beside = f.cost and edge - vx - costW - COL >= PEEK_LEAST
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
			costs[i] = m.cost and S.Money(m.cost) or (m.checking and Fmt.PENDING or "—")
			countW = math.max(countW, Rows.measureText("row", ("x%g"):format(m.count), 0))
			costW = math.max(costW, Rows.measureText("row", costs[i], 0))
		end
		local total = peek.total
		local totalWords = total and (total.checking and Fmt.PENDING or total.copper and S.Money(total.copper) or (C.Ready() and "Unpriced" or Fmt.PENDING))
		if totalWords then costW = math.max(costW, Rows.measureText("row", totalWords, 0)) end
		-- the rows the height holds, the total's line and a line of how many more kept
		local foot = total and pitch + 6 or 0
		local fit = math.max(0, math.floor((y - floor - 2 - foot) / pitch))
		local shown = #mats <= fit and #mats or math.max(0, fit - 1)
		local costEnd = edge
		local countEnd = costEnd - costW - COL
		local nameX = x0 + PADX + ROW_ICON + 6
		local nameW = math.max(1, countEnd - countW - COL - nameX)
		local topY = y
		for i = 1, shown do
			local m = mats[i]
			local rowTop = y
			y = y - AIR
			picture(m.icon, x0 + PADX + ROW_ICON / 2, y - S.SIZE.row / 2, ROW_ICON)
			words("row", m.name, m.unseen and Rows.UNSEEN or S.PARCHMENT, nameX, y, nameW, false)
			words("row", ("x%g"):format(m.count), S.PARCHMENT, countEnd, y, 0, false, "TOPRIGHT")
			words("row", costs[i], m.cost and S.PARCHMENT or S.CAPTION, costEnd, y, 0, false, "TOPRIGHT")
			y = y - S.SIZE.row - AIR
			if i % 2 == 0 then
				bands = bands + 1
				local b = st.peekBands[bands] or S.Band(P)
				st.peekBands[bands] = b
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
			st.peekRule = st.peekRule or S.Hairline(P, "ARTWORK")
			st.peekRule:SetColorTexture(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.3)
			st.peekRule:ClearAllPoints()
			st.peekRule:SetPoint("TOPLEFT", P, "TOPLEFT", x0 + PADX, y + 3)
			st.peekRule:SetWidth(room - 2 * PADX)
			st.peekRule:Fit()
			st.peekRule:Show()
			y = y - AIR
			words("row", total.missing > 0 and ("%d short"):format(total.missing) or total.estimate and "Estimate" or "To spend", S.LABEL, nameX, y, nameW, false)
			words("row", totalWords, total.checking and S.CAPTION or S.PARCHMENT, costEnd, y, 0, false, "TOPRIGHT")
			y = y - S.SIZE.row - AIR
		end
		st.peekBox = st.peekBox or S.Container(P)
		st.peekBox:Set(x0, topY, room, topY - y)
	end
	st.peekLines.used, st.peekIcons.used, st.peekBands.used = used, icons, bands
end

local function captions(lines, y, reads)
	for i, f in ipairs(st.facts) do
		local line = lines[i]
		f:SetShown(line ~= nil)
		if line then
			f:SetFontObject(line:find("^|cffffd100") and S.FONT.row or S.FONT.caption)
			f:SetWordWrap(true)
			f:ClearAllPoints()
			f.captionY = y
			f:SetPoint("TOPLEFT", st.preview, "TOPLEFT", S.CLEAR, y)
			f:SetWidth(st.preview:GetWidth() - 2 * S.CLEAR)
			local height = 0
			if reads and i == 2 and not WC.Mouse() then
				for _, read in ipairs(reads) do
					f:SetText(readWords(read))
					height = math.max(height, f:GetStringHeight())
				end
			end
			f:SetText(line)
			y = y - math.ceil(math.max(height, f:GetStringHeight()) + S.CLEAR)
		end
	end
	return y
end
function Preview.clear()
	hidePeek()
	if st.recordTip then st.recordTip:Hide() end
	st.chart:Hide()
	st.chartShown, st.previewWhere, st.peekSpell, st.previewSubject, st.previewChartable = nil, nil, nil, nil, false
	if st.previewRule then st.previewRule:Hide() end
	for _, f in ipairs(st.facts) do f:Hide() end
	st.factSummary:Hide()
end
local function chartFilters(ent)
	st.chartHouse:SetLabel("House: " .. (ent.place.house or MK.house() or "Unknown"))
	st.chartRange:SetLabel("Range: " .. Preview.CHART_RANGES[ent.range or 3][2])
	local hasVisit, waiting = MK.visitStatus()
	st.chartRefresh:SetShown(hasVisit)
	st.chartRefresh:SetLabel("Refresh")
	st.chartRefresh:SetEnabled(hasVisit and not waiting)
	local room = st.chart:GetWidth() - (hasVisit and st.chartRefresh:GetWidth()+36 or 0)
	local separate = st.chartHouse:GetWidth() + st.chartRange:GetWidth() + 68 <= room
	st.chartRange:SetShown(separate)
	if not separate then st.chartHouse:SetLabel("Filters") end
end

local function mapFacts(it,items,ent,model,target,linked,pageThing,hasStops,pace)
	local habitat = pageThing and it and it.zone and pageThing.maps[it.zone]
	-- A specific point (e.g. a flight stop) owns its map even if it links to an NPC.
	-- Otherwise resolve the selected record once for both the map and its captions.
	local sub, rowSubject
	local reader = getReader()
	if it and not it.e and it.map and it.placed then
		-- a place of no thing (where a quest's objective ticked): its spots, marked with the row's art
		sub = { map = it.map, placed = it.placed, atlas = it.atlas, set = items }
	elseif linked or (it and it.e and it.map) then
		sub = Store.read(reader,P.subject,it.e or Store.entryOf(target), it.map, it.placed, it.service)
		if not sub then
			local linkedEntry = it.e or Store.entryOf(target)
			return { item = it, missing = linkedEntry and Fmt.context(linkedEntry) or Store.known() and "Location unknown" or "Finding location" }
		end
		sub.set = items
		rowSubject = sub
	elseif it and it.zone then
		sub = habitat and Store.read(reader,P.subject,pageThing, it.zone) or { map = it.zone, whole = true }
	elseif ent.place.kind == "thing" then
		sub = Store.read(reader,P.subject,pageThing)
		if not pageThing then
			for _, x in ipairs(items) do
				if pace then pace() end
				if x.e and x.map then
					local placed = x.placed or placeOf(x.e,x.map,reader)
					if B.Place(placed) then
						sub = { e = x.e, map = x.map, placed = placed, set = items }
						break
					end
					sub = sub or { e = x.e, map = x.map, set = items }
				end
			end
		end
	end
	if not sub and ent.place.kind == "list" and ent.place.set == "zone" and type(ent.place.arg) == "number"
		and not (model and model.waiting and not hasStops) then
		sub = { map = ent.place.arg, whole = true, set = items }
	end
	if not sub and (ent.place.kind == "home" or (ent.place.set == "nearby" and not (model and model.waiting and not hasStops))) then
		sub = { map = player(), set = items, overview = true }
	end
	local lines, thingRows, zoneRows, where
	local rowHasOwn = rowSubject or it and (it.e or it.tile or it.zone or it.why or (it.whyLines and #it.whyLines > 0))
	if sub and sub.placed and sub.placed.reference then
		lines = { C.Claims.LEGEND }
	elseif ent.place.kind == "home" and not rowSubject then
		-- Home's picture names what it shows (the place), never the row's own words ("Find anything")
		lines = { ("|cffffd100%s|r"):format(zoneName(sub.map) or "") }
		zoneRows = zoneFactRows(sub.map)
	elseif pageThing and (not rowHasOwn or it.e == pageThing or habitat) then
		-- Keep the headline facts when selecting a habitat.
		local subject = sub or { e = pageThing }
		thingRows, where = Entity.thingFactRows(subject, presentation(pageThing, subject.map, subject.placed))
		lines = {}
	else
		lines, where = factLines(it, rowSubject)
		if not sub and #lines == 0 and ent.place.kind == "thing" then
			lines[1] = (Store.known() and not (host and host.isWaiting())) and "Location unknown" or Fmt.PENDING
		end
	end
	return { item=it, subject=sub, lines=lines, thingRows=thingRows, zoneRows=zoneRows, where=where }
end

function Preview.prepare(ent, model, items, it, hasStops, pace)
	if not items or not model or model.pendingModel or ent.place.set == "spells" or it and it.link or previewItem(it,ent) then return end
	local target = it and it.dest and it.dest.place.key
	if target and (target:match("^spell:") or target:match("^recipe:")) then return end
	local linked = target and (target:match("^npc:") or target:match("^object:"))
	local pageThing = ent.place.kind == "thing" and P.thingOf(ent.place.key) or nil
	return mapFacts(it,items,ent,model,target,linked,pageThing,hasStops,pace)
end

local function previewContents(prepared)
	st.previewSubject, st.previewWhere = nil, nil
	if st.previewRule then st.previewRule:Hide() end
	hidePeek()
	local model = getModel()
	if model and model.pendingModel then
		Map.noMap()
		Preview.clear()
		return
	end
	local it = Rows.shownItem()
	local items = Rows.items()
	local ent = top()
	if st.recordTip then st.recordTip:Hide() end
	local target = it and it.dest and it.dest.place.key
	local id = target and tonumber(target:match("^spell:(%d+)$"))
	local link = it and it.link and it.link.hyperlink
	st.previewSpell = id
	if link or id or ent.place.set == "spells" or ent.place.key and ent.place.key:match("^spell:") and not target then
		Map.noMap()
		Preview.clear()
		if not (link or id) then
			if ent.place.set == "spells" and model and model.count and model.count > 0 then
				captions({ "Select a spell to see its details." }, -WELL_PAD)
			end
			return
		end
		local lines = link and Item.tip(it.link.item, link) or C.BookSpellModel.tip(id)
		if #lines == 0 then
			if link and it.link.item then
				lines = Item.pendingTip(it.link.item)
			else
				if id then Fmt.want("spells", id); R.LoadSpell(id) end
				return captions({ Fmt.PENDING }, -WELL_PAD)
			end
		end
		st.recordTip = st.recordTip or S.TipBlock(st.preview)
		st.recordTip:Set(lines, WELL_PAD, -WELL_PAD, math.max(1, st.preview:GetWidth() - 2 * WELL_PAD),
			math.max(1, st.preview:GetHeight() - 2 * WELL_PAD))
		return
	end
	-- Preview the same recipe from its profession, search, or an item's recipe links.
	local spell = target and tonumber(target:match("^recipe:(%d+)$"))
	if spell then
		Map.noMap()
		Preview.clear()
		st.peekSpell = spell
		local peek = Item.recipePeek(spell)
		if peek then Preview.drawPeek(peek, -4) end
		return
	end
	st.peekSpell = nil
	if ent.place.kind == "chart" and host then host.onPriceVisit(ent.place) end
	local linked = target and (target:match("^npc:") or target:match("^object:"))
	local item = not linked and Src.Market() and previewItem(it, ent)
	local q, quoteHouse, quoteLook = MK.visitFor(ent.place, item)
	local f = item and MK.facts(ent.place.house or quoteHouse or MK.house(), item, true)
	if q and f then WC.ChartQuote(f.reads, quoteLook, quoteHouse, item) end
	local showPrices = q ~= nil
	for _, r in ipairs(f and f.reads or {}) do if r.low then showPrices = true break end end
	st.previewChartable = showPrices and ent.place.kind == "thing"
	local fullChart = ent.place.kind == "chart"
	if fullChart or (showPrices and not st.previewMap) then
		Map.noMap()
		-- under the chart: the item's price facts as rows, then the row's own words (a bag item's
		-- count and worth); on the Chart level, the read under the cursor
		local lines, cursor, reads, rows = {}, nil, nil, {}
		if fullChart then
			lines, cursor, reads = chartLines(ent, f or { reads = {} })
			if WC.Mouse() then
				chartFilters(ent)
			end
		else
			-- A listing check owns the price. The scan remains in the history graph.
			rows = q and {} or MK.priceRows(f)
			if ent.place.kind == "thing" and ent.place.key:match("^recipe:") then
				rows.heading = P.thingName("item:" .. item)
			end
			for _, l in ipairs(it and not it.e and it.whyLines or {}) do lines[#lines + 1] = l end
		end
		-- A quote owns one caption throughout the visit, including an unavailable or pending read.
		local quote = fullChart or ent.place.kind == "thing" and ent.place.key == "item:" .. item
		if quote then
			local noQuote = host and host.isDeferredQuote(ent.place) and "Listings: waiting for combat" or "Listings: not checked"
			table.insert(lines, 1, q and MK.quoteLabel(q) .. ": " .. MK.quoteWords(q) or noQuote)
		end
		st.chart:Show()
		local summaryW = math.max(1, st.preview:GetWidth() - 2 * MAP_INSET)
		local span = Preview.CHART_RANGES[fullChart and (ent.range or 3) or 3]
		if fullChart then
			local bottom = captions(lines, 0, reads)
			local inset = MAP_INSET + (WC.Mouse() and CONTROL or 0)
			local h = math.floor(st.preview:GetHeight() + bottom - inset - MAP_INSET - WELL_PAD)
			st.chart:SetHeight(math.max(1, h))
			for _, caption in ipairs(st.facts) do
				if caption:IsShown() then
					caption:SetPoint("TOPLEFT", st.preview, "TOPLEFT", S.CLEAR, caption.captionY - inset - h - WELL_PAD)
				end
			end
		end
		st.chart:Inspect(WC.Mouse() and readTip or nil)
		st.chart:Plot(f and f.reads or {}, nil, cursor, span[1], nil, st.chartShown == ent.place.id)
		st.chartShown = ent.place.id
		if fullChart then st.factSummary:Hide(); return end
		local startY = -(MAP_INSET + st.chart:GetHeight() + WELL_PAD)
		local maxH = math.max(0, st.preview:GetHeight() + startY - MAP_INSET)
		local y = st.factSummary:Set(rows, MAP_INSET, startY, summaryW, maxH) - S.CLEAR
		captions(lines, y)
		return
	end
	st.chart:Hide()
	st.chartShown = nil
	local pageThing = ent.place.kind == "thing" and P.thingOf(ent.place.key) or nil
	-- Selected item rows on non-map pages (e.g. Recipe reagents/products without market history) preview their item card.
	local rowItem = not pageThing and not linked and it and not it.e and (it.item or (it.link and it.link.item))
	if rowItem then
		Map.noMap()
		Preview.clear()
		local tip = Item.tip(rowItem)
		local lines = #tip > 0 and tip or Item.pendingTip(rowItem)
		st.recordTip = st.recordTip or S.TipBlock(st.preview)
		local tipW = math.max(1, st.preview:GetWidth() - 2 * WELL_PAD)
		local tipH = st.recordTip:Set(lines, WELL_PAD, -WELL_PAD, tipW, math.max(1, st.preview:GetHeight() - 2 * WELL_PAD))
		local extra = it.whyLines or {}
		if #extra > 0 then captions(extra, -(WELL_PAD + tipH + S.CLEAR)) end
		return
	end
	local facts = prepared
	if not facts or facts.item ~= it then
		facts = mapFacts(it,items,ent,model,target,linked,pageThing,#Rows.stops()>0)
	end
	if facts.missing then
		Map.noMap()
		Preview.clear()
		return captions({ facts.missing }, -WELL_PAD)
	end
	local sub, lines, thingRows, zoneRows = facts.subject, facts.lines, facts.thingRows, facts.zoneRows
	st.previewSubject, st.previewWhere = sub, facts.where
	local width = Map.width()
	Map.setHeight(math.max(1, math.floor(st.baseMapH)))
	if not sub or ent.place.kind == "home" and not (host and host.hasHomeRoom()) then Map.noMap() else Map.drawMap(sub) end
	local y = -(Map.isShown() and (MAP_INSET + Map.height() + WELL_PAD) or S.CLEAR)
	y = captions(lines, y)
	if not st.previewRule then
		st.previewRule = st.preview:CreateTexture(nil, "ARTWORK")
		st.previewRule:SetHeight(1)
		local c = S.BRONZE
		st.previewRule:SetColorTexture(c[1], c[2], c[3], 0.6)
	end
	st.previewRule:ClearAllPoints()
	-- the place's name stands midway between the map's foot and this rule, by its body (measured
	-- on the window: with the rule 6 under the lines' foot the name stood 1.5 px high)
	st.previewRule:SetPoint("TOPLEFT", st.preview, "TOPLEFT", S.CLEAR, y - 3)
	st.previewRule:SetPoint("TOPRIGHT", st.preview, "TOPRIGHT", -S.CLEAR, y - 3)
	st.previewRule:SetShown(ent.place.kind == "home")

	local rows = thingRows or zoneRows
	if rows then
		if zoneRows then y = y - S.SUMMARY.headH + WELL_PAD end
		st.factSummary:Set(rows, MAP_INSET, y, width, math.max(0, st.preview:GetHeight() + y - MAP_INSET))
	else
		st.factSummary:Hide()
	end
end
Preview.draw = WC.Perf.Wrap("Compendium preview", previewContents)

function Preview.updateMapGuide()
	local ent = top()
	if not (WC.Mouse() and ent and ent.place.kind == "map") then return end
	local label = GD.label()
	st.mapGuide:SetShown(label ~= nil)
	if label ~= st.mapGuide.label then
		st.mapGuide.label = label
		if label then st.mapGuide:SetLabel(label) end
	end
end

function Preview.drawMapChrome(ent, sub, chosen, ground, reference)
	local map = ent.place.map
	st.mapTools:SetShown(WC.Mouse())
	Preview.updateMapGuide()
	st.mapHeat:SetShown(Map.heatKey() ~= nil)
	st.mapHeat:SetLabel(Map.isHeat() and "Hide heat" or "Show heat", "Show heat")
	local lines
	if reference then
		lines = { zoneName(map), C.Claims.LEGEND }
	elseif ground then
		local _, px, py = player()
		local d = px and math.sqrt((px - ground.x) ^ 2 + (py - ground.y) ^ 2)
		lines = { "|cffffd100Ground never walked|r", d and ("%s from you; walk it with Harvest mode on (every nameplate, off the screen too)"):format(yards(d)) or "Walk it with Harvest mode on (every nameplate, off the screen too)" }
	elseif chosen and chosen.travel then
		lines = { chosen.name, table.concat(chosen.cols or {}, "  ") }
	elseif chosen then
		local all = factLines(chosen, sub)
		lines = { join("  ", all[1], all[2]), join("  ", all[3], all[#all] ~= all[3] and all[#all] or nil) }
	else
		lines = { ent.place.fromPointer and (zoneName(map) or "Map") or ((not (host and host.isWaiting()) and Store.mapsReady()) and "None here" or Fmt.PENDING) }
	end
	local mini = Map.frame()
	local w = Map.width() - 8
	for i = 1, 8 do
		local f = st.facts[i]
		if lines[i] then
			-- the thing's name, in gold, is the preview's heading: Body; its lines Small
			f:SetFontObject(lines[i]:find("^|cffffd100") and S.FONT.row or S.FONT.caption)
			f:SetText(lines[i])
			f:ClearAllPoints()
			f:SetPoint("TOPLEFT", mini, "BOTTOMLEFT", 4, -4 - (i - 1) * 16)
			f:SetWidth(w)
			f:Show()
		else
			f:Hide()
		end
	end
end
function Preview.hideMapChrome() st.mapTools:Hide() end

local function bindScripts()
	st.chartRefresh:SetScript("OnClick", function()
		local ent = top()
		if WC.Mouse() and ent and ent.place.kind == "chart" and MK.visitFor(ent.place) and host then
			host.onPriceVisit(ent.place, true); host.onDrawShown()
		end
	end)
	for _, button in ipairs({ st.chartHouse, st.chartRange }) do
		WC.MarkIgnored(button)
		button:SetScript("OnClick", function(self)
			local ent = top()
			if not WC.Mouse() or not ent or ent.place.kind ~= "chart" then return end
			local both = not st.chartRange:IsShown()
			local function pick(house, value)
				if ent ~= top() or not WC.Mouse() or not st.chart:IsVisible() then return end
				if house then ent.place.house, ent.read = value, nil else ent.range = value end
				if host then host.onDrawShown() end
			end
			if WC.InCombat() and WC.ShowMenu then
				local list = {}
				if self == st.chartHouse then
					for _, h in ipairs(MK.houses()) do
						list[#list + 1] = { h, function() pick(true, h) end }
					end
				end
				if both or self == st.chartRange then
					for i, span in ipairs(Preview.CHART_RANGES) do
						list[#list + 1] = { span[2], function() pick(false, i) end }
					end
				end
				return #list > 0 and WC.ShowMenu(list, self)
			end
			MenuUtil.CreateContextMenu(self, function(_, menu)
				if self == st.chartHouse then
					if both then menu:CreateTitle("House") end
					for _, h in ipairs(MK.houses()) do
						menu:CreateRadio(h, function(value) return (ent.place.house or MK.house()) == value end,
							function(value) pick(true, value) end, h)
					end
				end
				if both or self == st.chartRange then
					if both then menu:CreateTitle("Range") end
					for i, span in ipairs(Preview.CHART_RANGES) do
						menu:CreateRadio(span[2], function(value) return (ent.range or 3) == value end,
							function(value) pick(false, value) end, i)
					end
				end
			end)
		end)
	end
	st.mapOptions:SetScript("OnClick", function(self) if host then host.onShowMore(self) end end)
	st.mapHeat:SetScript("OnClick", Map.toggleHeat)
	WC.KeptHook(Preview, "guideDown", st.mapGuide, "OnMouseDown", function(self, button)
		if button == "LeftButton" then self.key, self.held = GD.intent() end
	end)
	WC.KeptHook(Preview, "guideLeave", st.mapGuide, "OnLeave", function(self) self.key = nil end)
	st.mapGuide:SetScript("OnClick", function(self)
		local key, held = GD.intent()
		if key and self.key == key and self.held == held then GD.toggle(); Preview.updateMapGuide() end
		self.key = nil
	end)
end

function Preview.build(parent)
	st.facts, st.peekLines, st.peekIcons, st.peekBands = {}, {}, {}, {}
	st.preview = CreateFrame("Frame", nil, parent)
	-- its lines never run on past the well's foot (at Small they stood over the legend)
	st.preview:SetClipsChildren(true)
	for i = 1, 8 do
		local f = st.preview:CreateFontString(nil, "OVERLAY", S.FONT.caption)
		f:SetJustifyH("LEFT")
		f:SetWordWrap(true)
		f:Hide()
		st.facts[i] = f
	end
	-- an item's prices over time, in the preview's place or across the page (the Chart)
	st.chart = WC.Chart(st.preview)
	st.chart:Hide()
	st.chartHouse = S.Button(st.chart)
	st.chartRange = S.Button(st.chart)
	st.chartRefresh = S.Button(st.chart)
	st.chartRefresh:SetPoint("BOTTOMRIGHT", st.chart, "TOPRIGHT", -16, 2)
	WC.MarkIgnored(st.chartRefresh)
	-- Button art extends 16 beyond each hit area; leave 4 between the painted ends.
	st.chartHouse:SetPoint("BOTTOMLEFT", st.chart, "TOPLEFT", 16, 2)
	st.chartRange:SetPoint("LEFT", st.chartHouse, "RIGHT", 36, 0)
	-- the preview's map, in a bark rim
	Map.build(st.preview, MAP_INSET)
	st.mapTools = CreateFrame("Frame", nil, st.preview)
	st.mapTools:SetPoint("BOTTOMLEFT", 4, 0)
	st.mapTools:SetPoint("BOTTOMRIGHT", -4, 0)
	st.mapTools:SetHeight(S.HEAD_H)
	st.mapTools:Hide()
	st.mapOptions = S.Button(st.mapTools)
	local options = st.mapOptions
	options:SetPoint("LEFT")
	WC.MarkIgnored(options)
	options:SetLabel("More")
	st.mapHeat = S.Button(st.mapTools)
	st.mapHeat:SetPoint("LEFT", options, "RIGHT", 8, 0)
	WC.MarkIgnored(st.mapHeat)
	st.mapGuide = S.Button(st.mapTools)
	st.mapGuide:SetPoint("RIGHT")
	WC.MarkIgnored(st.mapGuide)
	st.factSummary = S.Summary(st.preview)
	bindScripts()
end

function Preview.setBounds(shown, x, wellPad, reserve)
	st.preview:SetShown(shown)
	st.preview:ClearAllPoints()
	st.preview:SetPoint("TOPLEFT", x + wellPad, -wellPad)
	st.preview:SetPoint("BOTTOMRIGHT", -wellPad, wellPad + reserve)
end

function Preview.layout(kind, paneW, paneH)
	local full = kind == "map" or kind == "chart"
	local chartMouse = kind == "chart" and WC.Mouse()
	st.chartHouse:SetShown(chartMouse)
	st.chartRange:SetShown(chartMouse)
	st.chartRefresh:SetShown(chartMouse and MK.visitStatus())
	st.chart:SetPoint("TOPLEFT", MAP_INSET, -MAP_INSET - (chartMouse and CONTROL or 0))
	-- Preserve the map art's 3:2 aspect ceiling and the original equal split
	-- between picture and details. Both preview modes use exactly this rectangle.
	local w = math.max(1, paneW - 2 * MAP_INSET)
	local h = full and paneH - MAP_FOOT - (WC.Mouse() and CONTROL or 0)
		or math.min(w * 2 / 3, paneH / 2)
	h = math.max(1, math.floor(h))
	st.baseMapH = h
	Map.setSize(w, h)
	st.chart:SetSize(w, h)
	if chartMouse then chartFilters(top()) end
end

function Preview.bind(callbacks)
	host = callbacks
	Preview.host = callbacks
end

function Preview.hasRecordTip(itemKey) return st.recordTip and st.recordTip.item == itemKey end
function Preview.wantsSpell(id) return st.previewSpell == id or st.peekSpell == id end
function Preview.isChartable() return st.previewChartable and true or false end
function Preview.isMapView() return st.previewMap and true or false end
function Preview.toggleMapView() st.previewMap = not st.previewMap end
function Preview.wordsMoved(map, x, y)
	local cur = st.previewSubject
	return cur and cur.e and cur.map == map and cur.placed and st.previewWhere and whereWords(cur.placed, x, y, true, true) ~= st.previewWhere or false
end
function Preview.frame() return st.preview end
function Preview.facts() return st.facts end
function Preview.factSummary() return st.factSummary end
function Preview.chart() return st.chart end
function Preview.chartHouse() return st.chartHouse end
function Preview.chartRange() return st.chartRange end
function Preview.peekLines() return st.peekLines end
function Preview.peekSpell() return st.peekSpell end
function Preview.recordTip() return st.recordTip end
function Preview.baseMapH() return st.baseMapH end
function Preview.subject() return st.previewSubject end
function Preview.mapTools() return st.mapTools end
function Preview.mapHeat() return st.mapHeat end
function Preview.mapGuide() return st.mapGuide end
Preview.factLines = factLines
if st.preview then bindScripts() end
