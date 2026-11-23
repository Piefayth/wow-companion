-- The Loot tab in the Companion window (with the Agent loaded): a row of views
-- along the top (VIEWS), each a list down the left with the chosen thing's
-- ledger beside it, and its places on the map on the player's press. What the
-- player recorded and what Polestar's database says are always in separate
-- sections.
if not (WC.Companion and WC.Companion.AddTab) then return end

local S = WC.Style
local D = WC.LootData
local M = WC.Module("LootTab")
local LIST, HEAD = 250, 30
local COIN_ICON, NO_ICON = 133784, 134400
local TOP_ROOM, SECTION_ROOM, FOOT, MAX_ROW, MIN_ROW = 66, 30, 34, 24, 16
local COUNT_W, WORTH_W = 66, 96
local C_GREY = S.GREY
local PIN_LAYER = "loot"
local OWN, DATABASE = { 1, 0.82, 0 }, { 0.45, 0.7, 1 }
local page, list, content, detail, rows, mapButton
local STRIP = 36
local KEY_ROOM = 28 -- the d-pad's glyph, outside each end of the views
local strip
local viewTabs = {}
local view, picked = 1, {}
local chosen, chosenRow, pinned, mapWord
local open = {}
local draw, drawChosen

local function itemName(id)
	local name = C_Item.GetItemNameByID(id)
	if not name then
		C_Item.RequestLoadItemDataByID(id)
		return "..."
	end
	local colour = ITEM_QUALITY_COLORS[C_Item.GetItemQualityByID(id) or 1]
	return colour and (colour.hex .. name .. "|r") or name
end

local function itemRow(id, count, worth)
	return { texture = C_Item.GetItemIconByID(id) or NO_ICON, quality = C_Item.GetItemQualityByID(id),
		name = itemName(id), count = count, worth = worth }
end

local function dropRows(drops, of)
	local out = {}
	for _, d in ipairs(drops) do
		out[#out + 1] = itemRow(d.id, ("%d of %d"):format(d.n, of), D.Money(d.worth))
	end
	return out
end

local function levels(r)
	if not r.level then return "" end
	return r.levelMax and r.levelMax ~= r.level and (r.level .. "-" .. r.levelMax) or tostring(r.level)
end

local function npcZone(r)
	local s = r.spawns and r.spawns[1]
	return s and D.ZoneName(s.map) or (r.instance and r.instance:gsub("-", " ")) or "Unknown place"
end

-- the map points of a recorded spot table, { [map] = { [cell] = times } }
local function ownPoints(out, spots, label)
	for map, cells in pairs(spots or {}) do
		for cell, times in pairs(cells) do
			out[#out + 1] = { map = map, x = math.floor(cell / 100) + 0.5, y = cell % 100 + 0.5,
				label = ("%s (you, %d)"):format(label, times), color = OWN }
		end
	end
	return out
end

local function spawnPoints(out, spawns, label)
	for _, s in ipairs(spawns or {}) do
		out[#out + 1] = { map = s.map, x = s.x, y = s.y, f = s.f, label = label, color = DATABASE }
	end
	return out
end

-- docs: { title, big, sub, sections = { { label, right, rows } } }

local function mobNode(e, key)
	return { key = key .. e.id, name = e.name, line = ("%s  %d kills"):format(D.Money(e.worth), e.kills),
		doc = function()
			local sections = {}
			for _, s in ipairs(e.sections) do
				local out = {}
				if s.coin > 0 then
					out[1] = { texture = COIN_ICON, name = "Coin", count = "", worth = D.Money(s.coin) }
				end
				for _, r in ipairs(dropRows(s.drops, s.times)) do out[#out + 1] = r end
				sections[#sections + 1] = { label = s.apart and (s.label .. C_GREY .. "  not in the total|r") or s.label,
					right = D.Money(s.worth), rows = out }
			end
			local where = {}
			for map, kills in pairs(e.m.m or {}) do
				where[#where + 1] = { name = D.ZoneName(map), count = kills .. " kills", worth = "", sort = kills }
			end
			table.sort(where, function(a, b) return a.sort > b.sort end)
			if #where > 0 then sections[#sections + 1] = { label = "Where you killed them", right = "", rows = where } end
			return { title = e.name, big = D.Money(e.worth), sub = ("a kill, %d corpses"):format(e.corpses), sections = sections }
		end,
		pins = function()
			local out = ownPoints({}, e.m.p, e.name)
			local C = D.Codex()
			local r = C and C.Npc(e.id)
			return spawnPoints(out, r and r.spawns, e.name)
		end }
end

local function creatureNodes()
	local out = {}
	for _, e in ipairs(D.Mobs()) do out[#out + 1] = mobNode(e, "mob") end
	return out
end

local function zoneNodes()
	local by = {}
	for _, e in ipairs(D.Mobs()) do
		for map, kills in pairs(e.m.m or {}) do
			by[map] = by[map] or { kills = 0, mobs = {} }
			by[map].kills = by[map].kills + kills
			table.insert(by[map].mobs, e)
		end
	end
	local out = {}
	for map, z in pairs(by) do
		local name = D.ZoneName(map)
		out[#out + 1] = { key = "zone" .. map, name = name, line = ("%d creatures  %d kills"):format(#z.mobs, z.kills),
			sort = z.kills,
			kids = function()
				local kids = {}
				for _, e in ipairs(z.mobs) do kids[#kids + 1] = mobNode(e, "zone" .. map .. "mob") end
				return kids
			end,
			doc = function()
				local body = {}
				for _, e in ipairs(z.mobs) do
					body[#body + 1] = { name = e.name, count = (e.m.m[map] or 0) .. " kills", worth = D.Money(e.worth) }
				end
				return { title = name, sub = ("%d kills here"):format(z.kills),
					sections = { { label = "Best a kill", right = "", rows = body } } }
			end,
			pins = function()
				local out2 = {}
				for _, e in ipairs(z.mobs) do ownPoints(out2, { [map] = e.m.p and e.m.p[map] }, e.name) end
				return out2
			end }
	end
	table.sort(out, function(a, b) return a.sort > b.sort end)
	return out
end

local function sourceRows(id, limit)
	local out, spots = {}, {}
	local C, item = D.Codex(), nil
	item = C and C.Item(id)
	local got = {}
	for _, s in ipairs(item and item.sources or {}) do
		if (s.type == "drop" and s.npc) or (s.type == "object" and s.object) then got[#got + 1] = s end
	end
	table.sort(got, function(a, b) return (a.chance or 0) > (b.chance or 0) end)
	for i, s in ipairs(got) do
		if i > limit then break end
		local r = s.npc and C.Npc(s.npc) or C.Object(s.object)
		if r then
			local where = r.spawns and r.spawns[1] and D.ZoneName(r.spawns[1].map)
				or (s.instance and s.instance:gsub("-", " ")) or "?"
			out[#out + 1] = { name = ("%s, %s"):format(r.name or "?", where), count = s.npc and levels(r) or "node",
				worth = s.chance and ("%.1f%%"):format(s.chance) or "" }
			spawnPoints(spots, r.spawns, r.name)
		end
	end
	return out, spots
end

local function itemNode(id, key)
	local own = D.Sources()[id]
	local line = own and ("%d sources of yours"):format(#own) or D.Money(D.Price(id))
	return { key = key .. id, name = itemName(id), line = line,
		doc = function()
			local sections = {}
			if own then
				local body = {}
				for _, s in ipairs(own) do
					body[#body + 1] = { name = s.mob.name, count = ("%d of %d"):format(s.n, s.of),
						worth = ("%.0f%%"):format(100 * s.n / s.of) }
				end
				sections[1] = { label = "From your kills", right = "", rows = body }
			end
			local known = sourceRows(id, 12)
			if #known > 0 then sections[#sections + 1] = { label = "Polestar's database", right = "", rows = known } end
			return { title = itemName(id), big = D.Money(D.Price(id)), sub = "each, Horde house or vendor", sections = sections }
		end,
		pins = function()
			local _, out = sourceRows(id, 12)
			for _, s in ipairs(own or {}) do ownPoints(out, s.mob.m.p, s.mob.name) end
			return out
		end }
end

local function itemNodes()
	local ids = {}
	for id in pairs(D.Sources()) do ids[#ids + 1] = id end
	table.sort(ids, function(a, b)
		if D.Price(a) ~= D.Price(b) then return D.Price(a) > D.Price(b) end
		return a < b
	end)
	local out = {}
	for _, id in ipairs(ids) do out[#out + 1] = itemNode(id, "item") end
	return out
end

local function tallyNode(key, name, rec, spawns)
	local drops = D.Drops(rec.i, math.max(1, rec.n))
	local worth = (rec.c or 0) / math.max(1, rec.n)
	for _, d in ipairs(drops) do worth = worth + d.worth end
	return { key = key, name = name, line = ("%s  %d times"):format(D.Money(worth), rec.n), sort = worth,
		doc = function()
			return { title = name, big = D.Money(worth), sub = ("each, %d times"):format(rec.n),
				sections = { { label = "What it gave", right = "", rows = dropRows(drops, rec.n) } } }
		end,
		pins = function() return spawnPoints(ownPoints({}, rec.p, name), spawns, name) end }
end

local GATHER = { { "herb", "Herbs" }, { "mine", "Ore" }, { "object", "Chests and objects" } }
local function gatherNodes()
	local out = {}
	local C = D.Codex()
	for _, g in ipairs(GATHER) do
		local kids = {}
		for id, o in pairs(WowCompanionLootDB.nodes or {}) do
			if o.kind == g[1] then
				local r = C and C.Object(id)
				kids[#kids + 1] = tallyNode("node" .. id, r and r.name or ("Object " .. id), o, r and r.spawns)
			end
		end
		if #kids > 0 then
			table.sort(kids, function(a, b) return a.sort > b.sort end)
			out[#out + 1] = { key = "gather" .. g[1], name = g[2], line = #kids .. " kinds", kids = function() return kids end }
		end
	end
	return out
end

local function fishNodes()
	local out = {}
	local C = D.Codex()
	for map, sources in pairs(WowCompanionLootDB.fish or {}) do
		local kids = {}
		for id, rec in pairs(sources) do
			local r = id > 0 and C and C.Object(id)
			kids[#kids + 1] = tallyNode("fish" .. map .. "-" .. id, r and r.name or "Open water", rec)
		end
		table.sort(kids, function(a, b) return a.sort > b.sort end)
		out[#out + 1] = { key = "fishzone" .. map, name = D.ZoneName(map), line = #kids .. " sources",
			kids = function() return kids end }
	end
	return out
end

local function grindNodes()
	local out = {}
	for _, g in ipairs(D.Grind(UnitLevel("player"))) do
		local r = g.npc
		out[#out + 1] = { key = "grind" .. g.id, name = r.name, line = ("%s  level %s"):format(D.Money(g.worth), levels(r)),
			doc = function()
				local body = {}
				table.sort(g.drops, function(a, b) return a.chance * D.Price(a.id) > b.chance * D.Price(b.id) end)
				for _, d in ipairs(g.drops) do
					body[#body + 1] = itemRow(d.id, ("%.1f%%"):format(d.chance), D.Money(d.chance / 100 * D.Price(d.id)))
				end
				return { title = r.name, big = D.Money(g.worth), sub = ("materials a kill, level %s, %s"):format(levels(r), npcZone(r)),
					sections = { { label = "Polestar's database, an estimate", right = "", rows = body } } }
			end,
			pins = function() return spawnPoints({}, r.spawns, r.name) end }
	end
	return out
end

local function materialNodes()
	local out = {}
	local by = D.MaterialIDs()
	for _, kind in ipairs(D.MATERIALS) do
		local ids = by[kind[1]]
		if ids then
			out[#out + 1] = { key = "material" .. kind[1], name = kind[2], line = #ids .. " items",
				kids = function()
					local kids = {}
					for _, id in ipairs(ids) do kids[#kids + 1] = itemNode(id, "material") end
					table.sort(kids, function(a, b) return a.key < b.key end)
					return kids
				end }
		end
	end
	return out
end

local function sessionDoc()
	local s = WowCompanionLootDB.session
	local drops, worth = D.Drops(s and s.i, 1)
	local total = (s and s.c or 0) + worth
	local hours = s and math.max(time() - s.at, 60) / 3600 or 1
	return { title = "This session", big = D.Money(total),
		sub = ("%s an hour, %d kills"):format(D.Money(total / hours), s and s.k or 0), session = true,
		sections = { { label = "Coin", right = D.Money(s and s.c or 0), rows = {} },
			{ label = "Items", right = D.Money(worth), rows = (function()
				local body = {}
				for _, d in ipairs(drops) do body[#body + 1] = itemRow(d.id, "x" .. d.q, D.Money(d.worth)) end
				return body
			end)() } } }
end

local function sessionNodes()
	return { { key = "session", name = "This session", line = "kills, coin, an hour", doc = sessionDoc } }
end

local VIEWS = {
	{ "Creatures", "Best a kill", creatureNodes },
	{ "Zones", "Where you kill", zoneNodes },
	{ "Items", "What you've looted", itemNodes },
	{ "Gather", "Herbs, ore, chests", gatherNodes },
	{ "Fishing", "By zone", fishNodes },
	{ "Grind", "Near your level", grindNodes },
	{ "Materials", "Where anything drops", materialNodes },
	{ "Session", "Since you logged in", sessionNodes },
}

local function flatten(nodes, depth, out)
	for _, node in ipairs(nodes) do
		node.depth = depth
		out[#out + 1] = node
		if node.kids and open[node.key] then flatten(node.kids(), depth + 1, out) end
	end
	return out
end

-- the ledger's parts, reused at each draw
local texts, icons, vines = {}, {}, {}
local nText, nIcon, nVine = 0, 0, 0

local function begin()
	nText, nIcon, nVine = 0, 0, 0
	for _, t in ipairs(texts) do t:Hide() end
	for _, i in ipairs(icons) do i:Hide() end
	for _, v in ipairs(vines) do v:Hide() end
end

local function text(x, y, value, object, width, justify)
	nText = nText + 1
	local t = texts[nText]
	if not t then
		t = detail:CreateFontString(nil, "OVERLAY")
		t:SetWordWrap(false)
		texts[nText] = t
	end
	t:SetFontObject(object)
	t:SetTextColor(1, 1, 1)
	t:SetJustifyH(justify or "LEFT")
	t:ClearAllPoints()
	t:SetPoint("TOPLEFT", x, y)
	t:SetWidth(width)
	t:SetText(value)
	t:Show()
	return t
end

local function icon(y, size, texture, quality)
	nIcon = nIcon + 1
	local i = icons[nIcon]
	if not i then
		i = CreateFrame("Frame", nil, detail)
		i.tex = i:CreateTexture(nil, "ARTWORK")
		i.tex:SetAllPoints()
		i.tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		i.border = i:CreateTexture(nil, "OVERLAY")
		i.border:SetTexture([[Interface\Common\WhiteIconFrame]])
		i.border:SetAllPoints()
		icons[nIcon] = i
	end
	i:ClearAllPoints()
	i:SetPoint("TOPLEFT", 0, y)
	i:SetSize(size, size)
	i.tex:SetTexture(texture)
	local colour = quality and ITEM_QUALITY_COLORS[quality]
	i.border:SetShown(colour ~= nil)
	if colour then i.border:SetVertexColor(colour.r, colour.g, colour.b) end
	i:Show()
end

local function vine(y)
	nVine = nVine + 1
	local v = vines[nVine]
	if not v then
		v = CreateFrame("Frame", nil, detail)
		v:SetHeight(16)
		S.VineLine(v, "", false, true, true)
		vines[nVine] = v
	end
	v:ClearAllPoints()
	v:SetPoint("TOPLEFT", 0, y)
	v:SetPoint("TOPRIGHT", 0, y)
	v:Show()
end

local function ledgerRow(y, w, h, r)
	local size = math.max(12, h - 2)
	local mid = y - math.floor((h - 12) / 2)
	local x = 0
	if r.texture then
		icon(y - 1, size, r.texture, r.quality)
		x = size + 6
	end
	text(x, mid, r.name, "GameFontHighlightSmall", w - x - COUNT_W - WORTH_W)
	text(w - COUNT_W - WORTH_W, mid, C_GREY .. (r.count or "") .. "|r", "GameFontHighlightSmall", COUNT_W, "RIGHT")
	text(w - WORTH_W, mid, r.worth or "", "GameFontHighlightSmall", WORTH_W, "RIGHT")
end

local function drawDoc(doc)
	local w, h = detail:GetWidth(), detail:GetHeight() - FOOT
	text(0, -2, doc.title, "GameFontNormalLarge", w):SetTextColor(unpack(S.NAME_LIT))
	if doc.big then text(0, -26, doc.big, "GameFontNormalHuge", w * 0.5) end
	text(doc.big and w * 0.5 or 0, -34, C_GREY .. (doc.sub or "") .. "|r", "GameFontHighlightSmall",
		doc.big and w * 0.5 or w, doc.big and "RIGHT" or "LEFT")
	local sections = doc.sections or {}
	local lines = 0
	for _, s in ipairs(sections) do lines = lines + #s.rows end
	local room = h - TOP_ROOM - #sections * SECTION_ROOM
	local rowH = math.max(MIN_ROW, math.min(MAX_ROW, math.floor(room / math.max(1, lines))))
	local y, drawn = -TOP_ROOM, 0
	for _, s in ipairs(sections) do
		if y - SECTION_ROOM < -h then break end
		text(0, y, s.label, "GameFontNormal", w - WORTH_W)
		text(w - WORTH_W, y, s.right or "", "GameFontNormal", WORTH_W, "RIGHT")
		vine(y - 12)
		y = y - SECTION_ROOM
		for _, r in ipairs(s.rows) do
			if y - 2 * rowH < -h and drawn + 1 < lines then
				text(0, y - 2, ("%sand %d more|r"):format(C_GREY, lines - drawn), "GameFontHighlightSmall", w)
				return
			end
			ledgerRow(y, w, rowH, r)
			y = y - rowH
			drawn = drawn + 1
		end
	end
end

local function rowOf(i)
	local b = rows:Row(i)
	if b.wired then return b end
	b.wired = true
	-- only the lit row and the ledger change
	b:SetScript("OnEnter", function(self)
		if not self.node or chosen == self.node.key then return end
		if chosenRow then chosenRow:SetChosen(false) end
		chosen, chosenRow = self.node.key, self
		self:SetChosen(true)
		drawChosen(self.node)
	end)
	b:SetScript("OnClick", function(self)
		local node = self.node
		if not node then return end
		chosen = node.key
		if node.kids then open[node.key] = not open[node.key] or nil end
		draw()
	end)
	WC.MarkFocusable(b)
	return b
end

-- the d-pad's left and right change view, so the cursor never reaches this
-- button: it wears the square that presses it
local function setMapButton(word, enabled, act)
	mapWord = enabled and word or nil
	mapButton:SetLabel(enabled and (WowCompanion_Glyph("PAD3") .. " " .. word) or word)
	mapButton:SetEnabled(enabled)
	mapButton.act = act
	mapButton:Show()
end

local function paintViews()
	local tabW = (strip:GetWidth() - 2 * KEY_ROOM) / #VIEWS
	for i, b in ipairs(viewTabs) do
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", KEY_ROOM + (i - 1) * tabW, 0)
		b:SetSize(tabW, STRIP - 4)
		b:SetChosen(i == view)
	end
end

-- The view's tab lights and says Loading in this frame; its work, which can
-- read the whole database, runs in the next, so the press answers at once.
local loading
local function drawNext()
	paintViews()
	list.header:SetText(C_GREY .. "Loading...|r")
	if loading then return end
	loading = true
	C_Timer.After(0, function()
		loading = false
		draw()
		if page:IsVisible() then WC.Window.AimPage() end
	end)
end

local function setView(i)
	picked[view] = chosen
	view = (i - 1) % #VIEWS + 1
	chosen = picked[view]
	drawNext()
end

local function build(p)
	local body = CreateFrame("Frame", nil, p)
	body:SetPoint("TOPLEFT", 0, -STRIP - S.BLEED_Y)
	body:SetPoint("BOTTOMRIGHT")
	local parts = S.ListPage(body, LIST, HEAD, function() draw() end)
	list, content, detail = parts.list, parts.content, parts.detail
	rows = S.List(content)
	strip = CreateFrame("Frame", nil, p)
	strip:SetPoint("TOPLEFT")
	strip:SetPoint("TOPRIGHT")
	strip:SetHeight(STRIP - 4)
	for i, v in ipairs(VIEWS) do
		local b = S.ChoiceRow(strip)
		b.text:SetPoint("LEFT", 2, 0)
		b.text:SetPoint("RIGHT", -2, 0)
		b.text:SetJustifyH("CENTER")
		b:SetText(v[1])
		b:SetScript("OnClick", function() setView(i) end)
		viewTabs[i] = b
	end
	WC.Window.KeyGlyph(strip, "PADDLEFT"):SetPoint("CENTER", strip, "LEFT", KEY_ROOM / 2, 0)
	WC.Window.KeyGlyph(strip, "PADDRIGHT"):SetPoint("CENTER", strip, "RIGHT", -KEY_ROOM / 2, 0)
	-- the pad reaches these by d-pad left and right and square (p.pad)
	WC.MarkIgnored(strip)
	mapButton = S.Button(detail)
	mapButton:SetPoint("BOTTOMLEFT", -2, 0)
	mapButton:SetWidth(176)
	mapButton:SetScript("OnClick", function(self) if self.act then self.act() end end)
	WC.MarkIgnored(mapButton)
end

local function childLine(node)
	if node.depth == 0 and node.kids then return (open[node.key] and "- " or "+ ") .. node.name end
	local prefix = ("  "):rep(node.depth)
	return prefix .. (node.kids and ((open[node.key] and "- " or "+ ") .. node.name) or node.name)
end

draw = function()
	if not page:IsVisible() then return end
	paintViews()
	local shown = flatten(VIEWS[view][3](), 0, {})
	list.header:SetText(VIEWS[view][2])
	local found
	for _, node in ipairs(shown) do if node.key == chosen then found = node end end
	found = found or shown[1]
	chosen = found and found.key
	chosenRow = nil
	for i, node in ipairs(shown) do
		local b = rowOf(i)
		b.node = node
		b:SetLines(childLine(node), C_GREY .. (node.line or "") .. "|r")
		b:SetChosen(node.key == chosen)
		if node.key == chosen then chosenRow = b end
	end
	content:SetHeight(math.max(1, -rows:Lay(#shown, 0, 2)))
	drawChosen(found)
end

drawChosen = function(found)
	begin()
	if detail:GetWidth() < 10 or detail:GetHeight() < 10 then return end
	if not found then
		text(0, -2, C_GREY .. "Nothing here yet.|r", "GameFontNormalLarge", detail:GetWidth())
		mapButton:Hide()
	elseif found.doc then
		local doc = found.doc()
		drawDoc(doc)
		if doc.session then
			setMapButton("New session", true, function() D.NewSession() draw() end)
		elseif pinned == found.key then
			setMapButton("Clear map", true, function()
				WC.Use("pins").clear(PIN_LAYER)
				pinned = nil
				draw()
			end)
		else
			local points = WC.Use("pins") and found.pins and found.pins()
			local any = points and #points > 0 or false
			setMapButton(any and "Show on map" or "No map spots", any, function()
				WC.Use("pins").set(PIN_LAYER, points)
				pinned = found.key
				draw()
			end)
		end
	else
		text(0, -2, found.name, "GameFontNormalLarge", detail:GetWidth()):SetTextColor(unpack(S.NAME_LIT))
		text(0, -30, C_GREY .. "Press to open or close this list.|r", "GameFontHighlightSmall", detail:GetWidth())
		mapButton:Hide()
	end
end

local waiting
local function soon()
	if waiting or not page:IsVisible() then return end
	waiting = true
	C_Timer.After(0.2, function() waiting = false draw() end)
end

function M:Enable()
	self:Event("ITEM_DATA_LOAD_RESULT", soon)
	self:Event("LOOT_CLOSED", soon)
	self:On("MARKET_SCAN", function()
		D.Changed()
		soon()
	end)
end

WC.Companion.AddTab("Loot", function(p)
	page = p
	build(p) -- while hidden, where making frames costs the cursor nothing
	p.pad = {
		step = function(dir) setView(view + dir) end,
		square = function()
			if mapButton and mapButton:IsShown() and mapButton:IsEnabled() then mapButton:Click() end
		end,
		squareLabel = function()
			return mapButton and mapButton:IsShown() and mapWord or nil
		end,
		first = function() return chosenRow end,
	}
	p:HookScript("OnShow", function()
		D.Changed()
		drawNext()
	end)
end)
