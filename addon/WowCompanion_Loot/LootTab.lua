-- The Loot tab in the Companion window (with the Agent loaded): a row of views
-- along the top (VIEWS), each a list down the left with the chosen thing's
-- ledger beside it, and its places on the map on the player's press. What the
-- player recorded and what Polestar's database says are always in separate
-- sections. No group is a row that opens in place (the player, 2026-12-04): Zones and
-- Materials are lists of sets, cross going into one (WC.Style.Levels: the list its
-- things, the head naming it) and circle coming back; Gather and Fishing one list, its
-- runs (a kind, a zone's waters) under labels that are no stop (list:Label).
if not (WC.Companion and WC.Companion.AddTab) then return end

local S = WC.Style
local D = WC.LootData
local M = WC.Module("LootTab")
local LIST, HEAD = 250, 30
local COIN_ICON, NO_ICON = 133784, 134400
local OWN, DATABASE = { 1, 0.82, 0 }, { 0.45, 0.7, 1 }
local page, list, content, detail, rows, ledger
local views -- the row of views (WC.Window.Views)
local view, picked = 1, {}
local chosen, chosenRow, mapWord, mapAct
local lev = S.Levels() -- a set entered (a zone, a kind of material)
local draw, drawChosen, nearestFirst

local function itemName(id)
	local name = C_Item.GetItemNameByID(id)
	if not name then
		C_Item.RequestLoadItemDataByID(id)
		return "An item the game has not sent yet"
	end
	local colour = ITEM_QUALITY_COLORS[C_Item.GetItemQualityByID(id) or 1]
	return colour and (colour.hex .. name .. "|r") or name
end

local function itemRow(id, count, worth)
	return { texture = C_Item.GetItemIconByID(id) or NO_ICON, quality = C_Item.GetItemQualityByID(id),
		name = itemName(id), count = count, worth = worth }
end

local function pct(x)
	if x >= 0.1 then return ("%.0f%%"):format(100 * x) end
	return ("%.1f%%"):format(100 * x)
end

-- Every drop's row, wherever it is listed: its chance, and what one drop is worth (its average
-- stack), never its share of a kill, which read as the item's price (the player, 2026-12-02)
local function dropRow(id, chance, seen, each)
	return itemRow(id, seen and ("%s  (%s)"):format(pct(chance), seen) or pct(chance), D.Money(each))
end

-- each drop's chance on the corpses seen, most likely first
local function dropRows(drops, of)
	local sorted = {}
	for i, d in ipairs(drops) do sorted[i] = d end
	local function chance(d) return d.n / math.max(1, d.of or of) end
	table.sort(sorted, function(a, b)
		local ca, cb = chance(a), chance(b)
		if ca ~= cb then return ca > cb end
		if a.worth ~= b.worth then return a.worth > b.worth end
		return a.id < b.id
	end)
	local out = {}
	for _, d in ipairs(sorted) do
		out[#out + 1] = dropRow(d.id, chance(d), ("%d of %d"):format(d.n, d.of or of), d.each)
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

-- docs: Style.Ledger's (Core's Style.lua)

local function mobNode(e, key)
	return { key = key .. e.id, name = e.name, line = ("%s  %d kills%s"):format(D.Money(e.worth), e.kills, e.last and ("  " .. D.Day(e.last)) or ""),
		doc = function()
			local sections = {}
			for _, s in ipairs(e.sections) do
				local out = {}
				if s.coin > 0 then
					out[1] = { texture = COIN_ICON, name = "Coin", count = "", worth = D.Money(s.coin) }
				end
				for _, r in ipairs(dropRows(s.drops, s.times)) do out[#out + 1] = r end
				-- the corpses alone are the whole total: no heading repeating it (the player, 2026-12-02)
				local alone = #e.sections == 1
				sections[#sections + 1] = { label = not alone and (s.apart and "For quests" or s.label) or nil,
					right = not alone and (s.apart and S.GREY .. D.Money(s.worth) .. "|r" or D.Money(s.worth)) or nil, rows = out }
			end
			local where = {}
			for map, kills in pairs(e.m.m or {}) do
				where[#where + 1] = { name = D.ZoneName(map), count = kills .. " kills", worth = "", sort = kills }
			end
			table.sort(where, function(a, b) return a.sort > b.sort end)
			if #where > 0 then sections[#sections + 1] = { label = "Killed in", right = "", rows = where } end
			local sub = ("a kill, %d corpses"):format(e.corpses)
			if e.last then sub = sub .. ", last killed " .. D.Day(e.last) end
			return { title = e.name, big = D.Money(e.worth), sub = sub, sections = sections }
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
			return { title = itemName(id), big = D.Money(D.Price(id)), sub = "each, auction house or vendor", sections = sections }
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

-- a run of nodes under its label (the first node's), in out
local function run(out, label, nodes)
	if #nodes == 0 then return end
	nodes[1].label = ("%s  %s%d|r"):format(label, S.GREY, #nodes)
	for _, n in ipairs(nodes) do out[#out + 1] = n end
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
		table.sort(kids, function(a, b) return a.sort > b.sort end)
		run(out, g[2], kids)
	end
	return out
end

local function fishNodes()
	local out = {}
	local C = D.Codex()
	local maps = {}
	for map in pairs(WowCompanionLootDB.fish or {}) do maps[#maps + 1] = map end
	table.sort(maps, function(a, b) return D.ZoneName(a) < D.ZoneName(b) end)
	for _, map in ipairs(maps) do
		local kids = {}
		for id, rec in pairs(WowCompanionLootDB.fish[map]) do
			local r = id > 0 and C and C.Object(id)
			kids[#kids + 1] = tallyNode("fish" .. map .. "-" .. id, r and r.name or "Open water", rec)
		end
		table.sort(kids, function(a, b) return a.sort > b.sort end)
		run(out, D.ZoneName(map), kids)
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
				table.sort(g.drops, function(a, b)
					if a.chance ~= b.chance then return a.chance > b.chance end
					return a.id < b.id
				end)
				for _, d in ipairs(g.drops) do body[#body + 1] = dropRow(d.id, d.chance / 100, nil, D.Price(d.id)) end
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
			local function kids()
				local out2 = {}
				for _, id in ipairs(ids) do out2[#out2 + 1] = itemNode(id, "material") end
				table.sort(out2, function(a, b) return a.key < b.key end)
				return out2
			end
			out[#out + 1] = { key = "material" .. kind[1], name = kind[2], line = #ids .. " items", kids = kids,
				doc = function()
					local body = {}
					for _, n in ipairs(kids()) do body[#body + 1] = { name = n.name, count = "", worth = n.line } end
					return { title = kind[2], sub = ("%d items"):format(#ids), sections = { { label = "Items", right = "", rows = body } } }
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

-- on the cursor only the lit row and the ledger change
local function hover(node, row)
	if chosen == node.key then return end
	if chosenRow then chosenRow:SetChosen(false) end
	chosen, chosenRow = node.key, row
	row:SetChosen(true)
	drawChosen(node)
end
-- circle: back out of a set entered, else the window's own
local popLevel
local function setCircle()
	if page and page.pad then page.pad.circle = lev:Circle(popLevel) end
end
popLevel = function(from)
	chosen = from
	setCircle()
	draw()
	if page:IsVisible() then WC.Window.AimPage() end
end
-- a press on a set (a zone, a kind of material) enters it: the list its things, circle back
local function press(node)
	chosen = node.key
	if node.kids then
		lev:Push({ kids = node.kids, head = node.name }, node.key)
		chosen = nil
		setCircle()
		draw()
		if page:IsVisible() then WC.Window.AimPage() end
		return
	end
	draw()
end

-- the map action of the chosen thing: the page's button (WC.Window.PageButton),
-- square with the controller
local function setMap(word, act)
	mapWord, mapAct = word, act
end

local function paintViews() views:Paint(view) end

-- The view's tab lights and says Loading in this frame; its work, which can
-- read the whole database, runs in the next, so the press answers at once.
local loading
local function drawNext()
	paintViews()
	list.header:SetText(S.GREY .. "Loading|r")
	if loading then return end
	loading = true
	C_Timer.After(0, function()
		loading = false
		draw()
		if page:IsVisible() then WC.Window.AimPage() end
	end)
end

local function setView(i)
	if lev:Depth() == 0 then picked[view] = chosen end
	lev:Reset()
	setCircle()
	view = (i - 1) % #VIEWS + 1
	chosen = picked[view]
	drawNext()
end

local function build(p)
	local names = {}
	for i, v in ipairs(VIEWS) do names[i] = v[1] end
	views = WC.Window.Views(p, names, setView)
	local parts = S.ListPage(views.body, LIST, HEAD, function() draw() end)
	list, content, detail = parts.list, parts.content, parts.detail
	ledger = S.Ledger(detail)
	rows = S.List(content, hover, press)
end

draw = function()
	if not page:IsVisible() then return end
	paintViews()
	local top = lev:Top()
	local shown = top and top.kids() or VIEWS[view][3]()
	list.header:SetText(lev:Head(VIEWS[view][2]))
	local found
	for _, node in ipairs(shown) do if node.key == chosen then found = node end end
	found = found or shown[1]
	chosen = found and found.key
	chosenRow = nil
	for i, node in ipairs(shown) do
		local b = rows:Row(i)
		b.entry = node
		b:SetLines(node.name, S.GREY .. (node.line or "") .. "|r")
		b:SetChosen(node.key == chosen)
		if node.key == chosen then chosenRow = b end
		if node.label then rows:Label(i, node.label) end
	end
	content:SetHeight(math.max(1, -rows:Lay(#shown, 0, 2)))
	drawChosen(found)
end

-- points with those on the player's map first, nearest first: the arrow takes the first
nearestFirst = function(points)
	local map = C_Map.GetBestMapForUnit("player")
	local pos = map and C_Map.GetPlayerMapPosition(map, "player")
	local hidden = issecretvalue or function() return false end
	local px, py
	if pos and not hidden(pos.x) and not hidden(pos.y) then px, py = pos.x * 100, pos.y * 100 end
	local function key(p)
		if p.map ~= map or p.f or not px then return math.huge end
		return (p.x - px) ^ 2 + (p.y - py) ^ 2
	end
	table.sort(points, function(a, b) return key(a) < key(b) end)
	return points
end

drawChosen = function(found)
	ledger:Clear()
	if detail:GetWidth() < 10 or detail:GetHeight() < 10 then return end
	if not found then
		ledger:Text(0, -2, S.GREY .. "Nothing here yet.|r", "GameFontNormalLarge", detail:GetWidth())
		setMap(nil)
	else
		local doc = found.doc()
		ledger:Draw(doc)
		if doc.session then
			setMap("New session", function() D.NewSession() draw() end)
		elseif WC.Aim.Holds("loot", found.key) then
			-- the one aim (WC.Aim, Core's Aim.lua), shared with Explore and the Compendium
			setMap(WC.Aim.Words(true), function()
				WC.Aim.Release("loot")
				draw()
			end)
		else
			local points = WC.Aim.Can() and found.pins and nearestFirst(found.pins())
			local any = points and #points > 0 or false
			setMap(any and WC.Aim.Words(false) or nil, function()
				WC.Aim.Set("loot", found.key, points, found.name)
				draw()
			end)
		end
	end
end

local waiting
local function soon()
	if waiting or not page:IsVisible() then return end
	waiting = true
	C_Timer.After(0.2, function() waiting = false draw() end)
end

function M:Enable()
	WC.Aim.OnChange(function() if page and page:IsVisible() and chosen then draw() end end)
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
		spot = detail,
		spotCentre = true, -- the button centred on the foot plate
		square = function() if mapWord and mapAct then mapAct() end end,
		squareLabel = function() return mapWord end,
		first = function() return chosenRow end,
		-- the foot's words: cross into a set, circle back out of one
		prompts = function()
			if WC.Mouse() then return {} end
			local out = {}
			local node = chosenRow and chosenRow.entry
			if node and node.kids then out[1] = { "PAD1", "Open" } end
			if lev:Depth() > 0 then out[#out + 1] = { "PAD2", "Back" } end
			return out
		end,
	}
	p:HookScript("OnShow", function()
		D.Changed()
		drawNext()
	end)
end)
