-- The upper picture is sized only by layout. Captions and Summary share the
-- space below it. A full-page chart or map owns its own controls and footer.
local C, S = HarvestChecklist, WC.Style
local B, R, Src = C.Book, C.Game, C.Sources
local Fmt, Store, MK, Rows = C.BookFormat, C.BookStore, C.BookMarket, C.BookList
local P, Item, Entity, Loot = C.BookPlaces, C.BookItemModel, C.BookEntityModel, C.BookLootModel
local Map, GD = C.BookMap, C.BookGuide
local E, MP = Map.E, Map.MP
local Preview = WC.Kept("HarvestChecklist/BookPreview")
C.BookPreview = Preview
local UI, nav = Preview.view, Preview.nav
local placeOf, nameOf, zoneName, player = Store.placeOf, Fmt.nameOf, Fmt.zoneName, Fmt.player
local yards, money, join, plural = Fmt.yards, Fmt.money, Fmt.join, Fmt.plural
local levels, whereWords, gapsOf, says, todosOf = Fmt.levels, Fmt.whereWords, Fmt.gapsOf, Fmt.says, Fmt.todosOf
local WELL_PAD = S.PANEL_PAD -- a well's contents from its every edge
local MAP_INSET = 2 -- UI.mini and UI.chart sit 2 units inside UI.preview for their Style.BarkRim
local ARROW = C.MapArt.LOOK.arrow
local REACTION = { "hated", "hostile", "unfriendly", "neutral", "friendly", "honored", "revered", "exalted" }

local CONTROL = S.HEAD_H + S.CLEAR -- one button and the gap to the picture
local MAP_FOOT = 2 * S.SIZE.row + WELL_PAD -- map captions

local function presentation(e, map, placed)
	local opts = { heat = UI.heat and placed and not placed.observations and #placed.spots==0, fused = placed and placed.packed,
		drawn = E.sub and E.sub.e == e and E.sub.map == map and E.drawn }
	if opts.fused then
		local view = Map.peekFused(e, map)
		local here,x,y = player()
		if view and here == map and x then opts.coverage, opts.detail = C.Fused.Coverage(view,x,y) end
	end
	return placed, opts
end
local function factLines(it, subject)
	local out = {}
	local e = subject and subject.e or it and it.e
	local map, placed = subject and subject.map, subject and subject.placed
	local pmap, px, py = player()
	if it and it.tile then
		if e and it.unchecked then
			local d = B.Distance(it.placed, px, py)
			out[#out + 1] = ("Nearest unchecked: %s%s"):format(nameOf(e), d and (", " .. yards(d)) or "")
			out[#out + 1] = ("? %s"):format(C.BookIndex.check(it.pick))
		elseif e then
			out[#out + 1] = ("Nearest: %s, %s"):format(nameOf(e), it.right)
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
	local opts
	placed, opts = presentation(e, map, placed)
	if e.referenceOnly then out[#out+1] = C.Claims.REFERENCE
	elseif e.unseen then out[#out + 1] = S.GREY .. "Others only|r"
	elseif placed and placed.claimed then out[#out + 1] = S.GREY .. "Place: others'|r"
	elseif map then
		local n = #Store.othersAt(e, map)
		if n > 0 then out[#out + 1] = ("%sOthers: %s|r"):format(S.GREY, plural(n, "place", "places")) end
	end
	local word = B.Word(e)
	-- a creature's level and kills follow below; avoid emitting them twice via says()
	local about = word == "creature" and join(", ", Fmt.titleOf(e), Fmt.CLASS[e.class or ""]) or says(e, word)
	if about ~= "" then out[#out + 1] = about end
	local when, on = Fmt.during(e)
	if when then out[#out + 1] = ("Holiday: %s (%s)"):format(when, on and "on now" or "off") end
	if it.why then out[#out + 1] = it.why end
	if map and map == pmap then
		UI.previewWhere = not subject.pending and whereWords(placed, px, py, true, true) or nil
		out[#out + 1] = subject.pending and "Finding where it stands" or UI.previewWhere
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
	return out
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
local function zoneFactRows(map)
	local rows = {}
	local share = C.WalkedShare(map)
	if share then
		rows[1] = { "Walked", ("%d%%"):format(math.floor(share * 100 + 0.5)), share, sample = "100%" }
		for _, f in ipairs(map == player() and UI.model.homeFacts or {}) do rows[#rows + 1] = f end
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
-- (UI.peekLines: every word shown, the recipe's name first).
local PEEK_LEAST = 90 -- the least a fact's value is given beside its cost
local function hidePeek()
	for _, f in ipairs(UI.peekLines) do f:Hide() end
	for _, t in ipairs(UI.peekIcons) do S.Icon(UI.preview, t, nil) end
	for _, t in ipairs(UI.peekBands) do t:Hide() end
	if UI.peekBox then UI.peekBox:Hide() end
	if UI.peekRule then UI.peekRule:Hide() end
end
function Preview.drawPeek(peek, y)
	local PADX, GAP, ICON, COL, AIR, ROW_ICON = 8, 10, 32, 12, 5, 18
	local P = UI.preview
	local W = P:GetWidth() - 8
	local x0, right = 4 + PADX, 4 + W - PADX
	local room = math.max(1, right - x0)
	local floor = -(P:GetHeight() - 4)
	hidePeek()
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
		return wraps and Rows.measureText(face, text, w) or Rows.measureText(face, "0", 0)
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
			costs[i] = m.cost and S.Money(m.cost) or (m.checking and "checking" or "—")
			countW = math.max(countW, Rows.measureText("row", ("x%g"):format(m.count), 0))
			costW = math.max(costW, Rows.measureText("row", costs[i], 0))
		end
		local total = peek.total
		local totalWords = total and (total.checking and "checking" or total.copper and S.Money(total.copper) or "Unpriced")
		if totalWords then costW = math.max(costW, Rows.measureText("row", totalWords, 0)) end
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
			words("row", m.name, m.unseen and Rows.UNSEEN or S.PARCHMENT, nameX, y, nameW, false)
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
			words("row", total.missing > 0 and ("%d short"):format(total.missing) or total.estimate and "Estimate" or "To spend", S.LABEL, nameX, y, nameW, false)
			words("row", totalWords, total.checking and S.CAPTION or S.PARCHMENT, costEnd, y, 0, false, "TOPRIGHT")
			y = y - S.SIZE.row - AIR
		end
		UI.peekBox = UI.peekBox or S.Container(P)
		UI.peekBox:Set(x0, top, room, top - y)
	end
	for i = used + 1, #UI.peekLines do UI.peekLines[i]:Hide() end
end

local function captions(lines, y, reads)
	for i, f in ipairs(UI.facts) do
		local line = lines[i]
		f:SetShown(line ~= nil)
		if line then
			f:SetFontObject(line:find("^|cffffd100") and S.FONT.row or S.FONT.caption)
			f:SetWordWrap(true)
			f:ClearAllPoints()
			f.captionY = y
			f:SetPoint("TOPLEFT", UI.preview, "TOPLEFT", S.CLEAR, y)
			f:SetWidth(UI.preview:GetWidth() - 2 * S.CLEAR)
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
	if UI.recordTip then UI.recordTip:Hide() end
	UI.chart:Hide()
	UI.chartShown, UI.previewWhere, UI.peekSpell, UI.previewSubject, UI.previewChartable = nil, nil, nil, nil, false
	if UI.previewRule then UI.previewRule:Hide() end
	for _, f in ipairs(UI.facts) do f:Hide() end
	UI.factSummary:Hide()
end
local function chartFilters(ent)
	UI.chartHouse:SetLabel("House: " .. (ent.place.house or MK.house() or "Unknown"))
	UI.chartRange:SetLabel("Range: " .. Preview.CHART_RANGES[ent.range or 3][2])
	local q = MK.visit
	UI.chartRefresh:SetShown(q ~= nil)
	UI.chartRefresh:SetLabel("Refresh")
	UI.chartRefresh:SetEnabled(q and not q.wait or false)
	local room = UI.chart:GetWidth() - (q and UI.chartRefresh:GetWidth()+36 or 0)
	local separate = UI.chartHouse:GetWidth() + UI.chartRange:GetWidth() + 68 <= room
	UI.chartRange:SetShown(separate)
	if not separate then UI.chartHouse:SetLabel("Filters") end
end

local function previewContents()
	UI.previewSubject, UI.previewWhere = nil, nil
	if UI.previewRule then UI.previewRule:Hide() end
	hidePeek()
	local it = UI.items[UI.stops[Rows.shownStop()] or 0]
	local top = nav:Top()
	if UI.recordTip then UI.recordTip:Hide() end
	local target = it and it.dest and it.dest.place.key
	local id = target and tonumber(target:match("^spell:(%d+)$"))
	local link = it and it.link and it.link.hyperlink
	UI.previewSpell = id
	if link or id or top.place.set == "spells" or top.place.key and top.place.key:match("^spell:") and not target then
		Map.noMap()
		Preview.clear()
		if not (link or id) then
			if top.place.set == "spells" and UI.model.count and UI.model.count > 0 then
				captions({ "Select a spell to see its details." }, -WELL_PAD)
			end
			return
		end
		local lines = link and Item.tip(it.link.item, link) or C.BookSpellModel.tip(id)
		if #lines == 0 then return captions({ "Item details not available yet." }, -WELL_PAD) end
		UI.recordTip = UI.recordTip or S.TipBlock(UI.preview)
		UI.recordTip:Set(lines, WELL_PAD, -WELL_PAD, math.max(1, UI.preview:GetWidth() - 2 * WELL_PAD),
			math.max(1, UI.preview:GetHeight() - 2 * WELL_PAD))
		return
	end
	-- Preview the same recipe from its profession, search, or an item's recipe links.
	local spell = target and tonumber(target:match("^recipe:(%d+)$"))
	if spell then
		Map.noMap()
		Preview.clear()
		UI.peekSpell = spell
		Preview.drawPeek(Item.recipePeek(spell), -4)
		return
	end
	UI.peekSpell = nil
	if top.place.kind == "chart" then UI.priceVisit(top.place) end
	local linked = target and (target:match("^npc:") or target:match("^object:"))
	local item = not linked and Src.Market() and previewItem(it, top)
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
		local lines, cursor, reads, rows = {}, nil, nil, {}
		if fullChart then
			lines, cursor, reads = chartLines(top, f or { reads = {} })
			if WC.Mouse() then
				chartFilters(top)
			end
		else
			-- A listing check owns the price. The scan remains in the history graph.
			rows = q and {} or MK.priceRows(f)
			if top.place.kind == "thing" and top.place.key:match("^recipe:") then
				rows.heading = P.thingName("item:" .. item)
			end
			for _, l in ipairs(it and not it.e and it.whyLines or {}) do lines[#lines + 1] = l end
		end
		-- A quote owns one caption throughout the visit, including an unavailable or pending read.
		local quote = fullChart or top.place.kind == "thing" and top.place.key == "item:" .. item
		if quote then table.insert(lines, 1, q and MK.quoteLabel(q) .. ": " .. MK.quoteWords(q) or "Listings: not checked") end
		UI.chart:Show()
		local summaryW = math.max(1, UI.preview:GetWidth() - 2 * MAP_INSET)
		local span = Preview.CHART_RANGES[fullChart and (top.range or 3) or 3]
		if fullChart then
			local bottom = captions(lines, 0, reads)
			local inset = MAP_INSET + (WC.Mouse() and CONTROL or 0)
			local h = math.floor(UI.preview:GetHeight() + bottom - inset - MAP_INSET - WELL_PAD)
			UI.chart:SetHeight(math.max(1, h))
			for _, caption in ipairs(UI.facts) do
				if caption:IsShown() then
					caption:SetPoint("TOPLEFT", UI.preview, "TOPLEFT", S.CLEAR, caption.captionY - inset - h - WELL_PAD)
				end
			end
		end
		UI.chart:Inspect(WC.Mouse() and readTip or nil)
		UI.chart:Plot(f and f.reads or {}, nil, cursor, span[1], nil, UI.chartShown == top.place.id)
		UI.chartShown = top.place.id
		if fullChart then return end
		local startY = -(MAP_INSET + UI.chart:GetHeight() + WELL_PAD)
		local maxH = math.max(0, UI.preview:GetHeight() + startY - MAP_INSET)
		local y = UI.factSummary:Set(rows, MAP_INSET, startY, summaryW, maxH) - S.CLEAR
		captions(lines, y)
		return
	end
	UI.chart:Hide()
	UI.chartShown = nil
	local pageThing = top.place.kind == "thing" and P.thingOf(top.place.key) or nil
	local habitat = pageThing and it and it.zone and pageThing.maps[it.zone]
	-- A specific point (e.g. a flight stop) owns its map even if it links to an NPC.
	-- Otherwise resolve the selected record once for both the map and its captions.
	local sub, rowSubject
	if it and not it.e and it.map and it.placed then
		-- a place of no thing (where a quest's objective ticked): its spots, marked with the row's art
		sub = { map = it.map, placed = it.placed, atlas = it.atlas, set = UI.items }
	elseif linked or (it and it.e and it.map) then
		sub = P.subject(it.e or Store.entryOf(target), it.map, it.placed, it.service)
		if not sub then
			Map.noMap()
			Preview.clear()
			local linkedEntry = it.e or Store.entryOf(target)
			captions({ linkedEntry and Fmt.context(linkedEntry) or Store.known() and "Location unknown" or "Finding location" }, -WELL_PAD)
			return
		end
		sub.set = UI.items
		rowSubject = sub
	elseif it and it.zone then
		sub = habitat and P.subject(pageThing, it.zone) or { map = it.zone, whole = true }
	elseif top.place.kind == "thing" then
		sub = P.subject(pageThing)
		if not pageThing then
			for _, x in ipairs(UI.items) do
				if x.e and x.map then
					local placed = x.placed or placeOf(x.e, x.map,"page")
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
	if not sub and (top.place.kind == "home" or top.place.set == "nearby") then
		sub = { map = player(), set = UI.items, overview = true }
	end
	UI.previewSubject = sub
	local lines, thingRows, zoneRows
	local rowHasOwn = rowSubject or it and (it.e or it.tile or it.zone or it.why or (it.whyLines and #it.whyLines > 0))
	if sub and sub.placed and sub.placed.reference then
		lines = { C.Claims.LEGEND }
	elseif top.place.kind == "home" and not rowSubject then
		-- Home's picture names what it shows (the place), never the row's own words ("Find anything")
		lines = { ("|cffffd100%s|r"):format(zoneName(sub.map) or "") }
		zoneRows = zoneFactRows(sub.map)
	elseif pageThing and (not rowHasOwn or it.e == pageThing or habitat) then
		-- Keep the headline facts when selecting a habitat.
		local subject = sub or { e = pageThing }
		thingRows, UI.previewWhere = Entity.thingFactRows(subject, presentation(pageThing, subject.map, subject.placed))
		lines = {}
	else
		lines = factLines(it, rowSubject)
		if not sub and #lines == 0 and top.place.kind == "thing" then lines[1] = "Location unknown" end
	end
	local width = UI.mini:GetWidth()
	local room = UI.preview:GetHeight() - 2 * MAP_INSET - WELL_PAD
	local card = thingRows and UI.factSummary:Plan(thingRows, width, math.max(0, room - UI.baseMapH))
	local height = card and math.min(width * 2/3, room - card.totalH) or UI.baseMapH
	UI.mini:SetHeight(math.max(1, math.floor(height)))
	if not sub or top.place.kind == "home" and not UI.homeRoom then Map.noMap() else Map.drawMap(sub) end
	local y = -(UI.mini:IsShown() and (MAP_INSET + UI.mini:GetHeight() + WELL_PAD) or S.CLEAR)
	y = captions(lines, y)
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

	local rows = thingRows or zoneRows
	if rows then
		if zoneRows then y = y - S.SUMMARY.headH + WELL_PAD end
		if card and UI.mini:IsShown() then UI.factSummary:Paint(card, MAP_INSET, y, width)
		else UI.factSummary:Set(rows, MAP_INSET, y, width, math.max(0, UI.preview:GetHeight() + y - MAP_INSET)) end
	else
		UI.factSummary:Hide()
	end
end
Preview.draw = WC.Perf.Wrap("Compendium preview", previewContents)

function Preview.build(view)
	UI = view
	UI.facts, UI.peekLines, UI.peekIcons, UI.peekBands = {}, {}, {}, {}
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
	UI.mini:SetPoint("TOPLEFT", MAP_INSET, -MAP_INSET)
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
	UI.mapTools:SetHeight(S.HEAD_H)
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
	UI.mini:EnableMouse(true)
	UI.mini:EnableMouseWheel(true)
	UI.mini:RegisterForDrag("LeftButton")
	UI.factSummary = S.Summary(UI.preview)
end

function Preview.layout(kind, paneW, paneH)
	local full = kind == "map" or kind == "chart"
	local chartMouse = kind == "chart" and WC.Mouse()
	UI.chartHouse:SetShown(chartMouse)
	UI.chartRange:SetShown(chartMouse)
	UI.chartRefresh:SetShown(chartMouse and MK.visit ~= nil)
	UI.chart:SetPoint("TOPLEFT", MAP_INSET, -MAP_INSET - (chartMouse and CONTROL or 0))
	-- Preserve the map art's 3:2 aspect ceiling and the original equal split
	-- between picture and details. Both preview modes use exactly this rectangle.
	local w = math.max(1, paneW - 2 * MAP_INSET)
	local h = full and paneH - MAP_FOOT - (WC.Mouse() and CONTROL or 0)
		or math.min(w * 2 / 3, paneH / 2)
	h = math.max(1, math.floor(h))
	UI.baseMapH = h
	UI.mini:SetSize(w, h)
	UI.chart:SetSize(w, h)
	if chartMouse then chartFilters(nav:Top()) end
end

function Preview.updateMapGuide()
	if not (WC.Mouse() and nav:Top().place.kind == "map") then return end
	local label = GD.label()
	UI.mapGuide:SetShown(label ~= nil)
	if label ~= UI.mapGuide.label then
		UI.mapGuide.label = label
		if label then UI.mapGuide:SetLabel(label) end
	end
end

function Preview.bind(view, stack)
	UI, nav = view, stack
	Preview.view, Preview.nav = UI, nav
	UI.factLines, UI.updateMapGuide = factLines, Preview.updateMapGuide
	UI.chartRefresh:SetScript("OnClick", function()
		local ent = nav:Top()
		if WC.Mouse() and ent.place.kind == "chart" and MK.visit and MK.visit.place == ent.place then
			UI.priceVisit(ent.place, true); UI.drawShown()
		end
	end)
	for _, button in ipairs({ UI.chartHouse, UI.chartRange }) do
		WC.MarkIgnored(button)
		button:SetScript("OnClick", function(self)
			local ent = nav:Top()
			if not WC.Mouse() or ent.place.kind ~= "chart" then return end
			local both = not UI.chartRange:IsShown()
			local function pick(house, value)
				if ent ~= nav:Top() or not WC.Mouse() or not UI.chart:IsVisible() then return end
				if house then ent.place.house, ent.read = value, nil else ent.range = value end
				UI.drawShown()
			end
			if WC.InCombat() and WC.ShowMenu then
				local list = {}
				if self == UI.chartHouse then
					for _, h in ipairs(MK.houses()) do
						list[#list + 1] = { h, function() pick(true, h) end }
					end
				end
				if both or self == UI.chartRange then
					for i, span in ipairs(Preview.CHART_RANGES) do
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
					for i, span in ipairs(Preview.CHART_RANGES) do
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
		if key and self.key == key and self.held == held then GD.toggle(); Preview.updateMapGuide() end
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
end
if UI then Preview.bind(UI, nav) end
