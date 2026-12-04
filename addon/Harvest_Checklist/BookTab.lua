-- The Compendium tab in the Companion window: what Harvest saw, browsed as lists (Book.lua's
-- rules; the player, 2026-12-04: "nearby vendors, their ranges, what they sell, etc", "just
-- needs to be nice and browsable", "the map should go to what you're looking at"). A row of
-- views along the top, one per list (Vendors, Trainers, Quest givers, Services, Creatures,
-- Objects: B.KINDS), each a list down the left (WC.Style.ListPage) and the chosen entry's
-- details beside it as a ledger (Style.Ledger): its name, level and standing, how far it is,
-- a map of where it stands under the head, then what its records leave open (its gaps), what
-- it sells, teaches, offers and takes, the services it opened, its drops (WoW Companion: Loot's
-- tallies, when loaded) and the zones it was seen in. Only Harvest's records: nothing of a
-- database (the player: "leave db out in first pass"); a creature stands where T.Places puts
-- it with no database spawn, an object where the player stood as it was opened.
-- The list is near you (the map the player is on: what was seen on it, nearest first, the
-- unplaced after by name) or everywhere (by name, each with the zone it was last seen in);
-- triangle (a right click) switches. The map follows the cursor: the chosen entry's map
-- centred on where it stands (a spot's pin, a roaming creature's patches, an area's disc), the
-- player's arrow when it is the map the player is on. Square (the page's button) aims the
-- nav provider's arrow and the pins provider's pin at it, and again lets go.
-- Controller: the rows are Blizzard's cursor's (Style.List), the d-pad's left and right the
-- views (pad.step). Drawn only while shown; a record changes only its entry's place.
if not (WC.Companion and WC.Companion.AddTab) then return end

local C = HarvestChecklist
local B, T = C.Book, C.QuestionRules
local S = WC.Style
local LIST, HEAD = 250, 30
local MAP_H = 170 -- the details' map's height
local MARGIN = 40 -- yards round where a thing stands that its map shows
local LEAST = 160 -- the least span of the map shown, yards
local PIN, ARROW = 16, 18
local PIN_LAYER = "compendium"
local NO_ICON, COIN_ICON = 134400, 133784
local DISC = [[Interface\CharacterFrame\TempPortraitAlphaMask]] -- a white disc (Blizzard's portrait mask)
local AREA = { 0.95, 0.8, 0.45, 0.22 } -- where a creature may stand: Explore's colours
local ROAM = { 0.55, 0.75, 1, 0.16 } -- where it roams
-- each list's pin, the map's own icons (Explore's PINS)
local ATLAS = { vendor = "crosshair_buy_32", trainer = "crosshair_trainer_32", giver = "questnormal",
	service = "chatballon", creature = "vignettekill", object = "vignetteloot" }
local NODES = { [182] = "professions_tracking_herb", [186] = "professions_tracking_ore" }
local NODE_WORDS = { [182] = "Herb", [186] = "Ore" }
local REACTION = { "hated", "hostile", "unfriendly", "neutral", "friendly", "honored", "revered", "exalted" }
local CLASS = { elite = "elite", rare = "rare", rareelite = "rare elite", worldboss = "boss", minus = "minor", trivial = "trivial" }
local STATE = { offer = "offered", active = "in your log", ready = "ready to hand in" }
-- the game's interaction windows by the name Harvest writes (Units.lua), in words
local SERVICE = { banker = "Banker", taxiNode = "Flight master", binder = "Innkeeper", mailInfo = "Mailbox",
	auctioneer = "Auctioneer", stableMaster = "Stable master", battleMaster = "Battlemaster", guildBanker = "Guild bank",
	registrar = "Guild registrar", petitionVendor = "Charters", guildTabardVendor = "Guild tabards",
	talentMaster = "Talents", spiritHealer = "Spirit healer", areaSpiritHealer = "Spirit healer",
	transmogrifier = "Transmogrifier", characterBanker = "Banker", accountBanker = "Warband bank", gossip = "Talk" }

local book = B.Facts()
local version = 0           -- counts every change of what Harvest saw
local places, placeKeys = {}, {} -- npc:map -> T.Places' answer; npc -> { key, ... } cached for it
C.OnRecord(function(rec, time)
	local kind, id = B.Add(book, rec, time)
	if not kind then return end
	version = version + 1
	if kind == "npc" then
		for _, k in ipairs(placeKeys[id] or {}) do places[k] = nil end
		placeKeys[id] = nil
	end
end)

local page, list, content, detail, rows, ledger, views
local mini, view, canvas, art, marks -- the details' map: its frame, the view clipped, the canvas moved under it
local pins, discs = {}, {}
local arrow
local kind, here = 1, true -- the view shown (B.KINDS'), and near you or everywhere
local chosen, chosenRow
local drawnAt, drawnMap, drawnX, drawnY -- what the list was drawn at: the version, the player's map and place
local shownOn -- the details' map as drawn: { map, m, CW, CH }, for the arrow
local MOVED = 10 -- yards the player walks before the near list's distances are drawn again
local aimedAt -- the key of the entry aimed at
local draw, drawChosen

-- Where entry e stands on map: T.Places' answer for a creature, the points the player opened an
-- object from for one; nil when it has none there. A creature's is solved once and kept until a
-- record of it comes (C.OnRecord above). The lists ask with later: an unsolved one is queued for
-- solving a few milliseconds a frame (BUDGET: the first solves of a crowded map's creatures took
-- 420 ms in Lua 5.1 on Orgrimmar's journal, 2026-12-04; once solved, 6 ms), and is unknown (nil,
-- true) until then; with cached, one never solved is left unknown and not queued.
local BUDGET = 4 -- milliseconds a frame
local queue, queued = {}, {} -- { e, map, key } to solve, oldest first; key -> true while queued
local function placeOf(e, map, later, cached)
	local m = map and C.Map(map)
	if not m then return nil end
	if e.object then
		local pts = e.points[map]
		if not pts then return nil end
		local spots = {}
		for _, p in ipairs(pts) do spots[#spots + 1] = { x = p.x / 1000 * m.w, y = p.y / 1000 * m.h, r = 0 } end
		return { spots = spots, areas = {} }
	end
	local key = e.npc .. ":" .. map
	local p = places[key]
	if p == nil then
		if cached then return nil end
		if later then
			if not queued[key] then
				queued[key] = true
				queue[#queue + 1] = { e = e, map = map, key = key }
			end
			return nil, true
		end
		p = T.Places(C.Facts(), map, m, e.npc, nil)
		if #p.spots == 0 and #p.areas == 0 and not p.patches then p = false end
		places[key] = p
		local ks = placeKeys[e.npc] or {}
		placeKeys[e.npc] = ks
		ks[#ks + 1] = key
	end
	return p or nil
end
-- the queue solved for a few milliseconds; true when one was
local function solve()
	if #queue == 0 then return false end
	local start, i = debugprofilestop(), 0
	while i < #queue and debugprofilestop() - start < BUDGET do
		i = i + 1
		local q = queue[i]
		queued[q.key] = nil
		placeOf(q.e, q.map)
	end
	for _ = 1, i do table.remove(queue, 1) end
	return i > 0
end

local function nameOf(e)
	if e.npc then return C.NpcName(e.npc) end
	return ("%s %d"):format(NODE_WORDS[e.gather] or "Object", e.object)
end

local function zoneName(map)
	local info = map and C_Map.GetMapInfo(map)
	return info and info.name or "Unknown place"
end

-- the map the entry was last recorded on
local function lastMap(e)
	local best, at
	for map, t in pairs(e.maps) do
		if not at or t > at then best, at = map, t end
	end
	return best
end

-- the player's map and place on it in yards
local function player()
	local map = C_Map.GetBestMapForUnit("player")
	local m = map and C.Map(map)
	local pos = m and C_Map.GetPlayerMapPosition(map, "player")
	if not pos then return map end
	return map, pos.x * m.w, pos.y * m.h
end

-- resolved corpses by creature (T.Resolved), made once per change
local resolved, resolvedAt
local function resolvedOf(npc)
	if resolvedAt ~= version then resolved, resolvedAt = T.Resolved(C.Facts()), version end
	return resolved[npc] or 0
end

-- its gaps on map, where it stands there as placed says
local function gapsOf(e, placed)
	return B.Gaps(e, e.npc and resolvedOf(e.npc), T.TRIALS, placed)
end

local function levels(e)
	if not e.level then return nil end
	return e.level.lo == e.level.hi and ("level %d"):format(e.level.lo) or ("level %d-%d"):format(e.level.lo, e.level.hi)
end

-- a line of what the entry is: level, kind, standing
local function about(e)
	local parts = {}
	if e.npc then
		parts[#parts + 1] = levels(e)
		parts[#parts + 1] = CLASS[e.class or ""]
		parts[#parts + 1] = REACTION[e.reaction or 0]
		if e.attack then parts[#parts + 1] = "can be attacked" end
	elseif e.gather then
		parts[#parts + 1] = ("a %s node, opened %d times"):format(NODE_WORDS[e.gather]:lower(), e.opened)
	else
		parts[#parts + 1] = ("opened %d times"):format(e.opened)
	end
	local out = {}
	for _, p in ipairs(parts) do if p then out[#out + 1] = p end end
	return table.concat(out, ", ")
end

local function yards(d) return ("%d yd"):format(math.floor(d + 0.5)) end

-- the list shown: each { e, key, name, dist, line }
local function entries()
	local k = B.KINDS[kind]
	local map, px, py = player()
	local out = {}
	for _, e in ipairs(B.List(book, k.key)) do
		if not here or (map and e.maps[map]) then
			local key = (e.npc and "npc:" .. e.npc) or "object:" .. e.object
			local row = { e = e, key = key, name = nameOf(e) }
			local on = here and map or lastMap(e)
			local placed, pending = placeOf(e, on, here, not here)
			if here and px then row.dist = B.Distance(placed, px, py) end
			local gaps = gapsOf(e, placed)
			local first = here and (row.dist and yards(row.dist) or pending and "finding its place" or "not placed") or zoneName(on)
			row.line = #gaps > 0 and ("%s  %s"):format(first, S.GREY .. gaps[1].words .. "|r") or first
			out[#out + 1] = row
		end
	end
	table.sort(out, function(a, b)
		if (a.dist ~= nil) ~= (b.dist ~= nil) then return a.dist ~= nil end
		if a.dist and a.dist ~= b.dist then return a.dist < b.dist end
		if a.name ~= b.name then return a.name < b.name end
		return a.key < b.key
	end)
	return out, map
end

-- The details' map: the entry's map centred on where it stands
local function texture(pool, i, layer)
	local t = pool[i]
	if not t then
		t = marks:CreateTexture(nil, layer or "ARTWORK")
		pool[i] = t
	end
	t:Show()
	return t
end
local function hideFrom(pool, n) for i = n + 1, #pool do pool[i]:Hide() end end

-- the player's arrow on the details' map, when it is the map the player is on
local function drawArrow()
	local pmap, ppx, ppy = player()
	local on = shownOn
	if not (on and pmap == on.map and ppx) then return arrow:Hide() end
	arrow:ClearAllPoints()
	arrow:SetPoint("CENTER", canvas, "TOPLEFT", ppx / on.m.w * on.CW, -ppy / on.m.h * on.CH)
	arrow:SetRotation(GetPlayerFacing() or 0)
	arrow:Show()
end

-- no map in the details: none of its marks either
local function noMap()
	mini:Hide()
	shownOn = nil
	hideFrom(discs, 0)
	hideFrom(pins, 0)
	arrow:Hide()
end

local function drawMap(e, map, atlas)
	local layer = map and art:Draw(map)
	local m = map and C.Map(map)
	local VW, VH = mini:GetWidth(), mini:GetHeight()
	if not (layer and m) or VW < 10 or VH < 10 then return noMap() end
	mini:Show()
	local placed = placeOf(e, map)
	-- what to show: where it stands and MARGIN round it, at least LEAST across, at most the map
	local x0, y0, x1, y1
	local function take(p)
		local r = p.r or 0
		x0, y0 = math.min(x0 or p.x - r, p.x - r), math.min(y0 or p.y - r, p.y - r)
		x1, y1 = math.max(x1 or p.x + r, p.x + r), math.max(y1 or p.y + r, p.y + r)
	end
	for _, l in ipairs(placed and { placed.spots, placed.areas, placed.patches or {} } or {}) do
		for _, p in ipairs(l) do take(p) end
	end
	local cx, cy, span
	if x0 then
		cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
		span = math.max(LEAST, x1 - x0 + 2 * MARGIN, (y1 - y0 + 2 * MARGIN) * VW / VH)
	else
		cx, cy, span = m.w / 2, m.h / 2, m.w
	end
	-- pixels a yard: the span across the view, never less than the whole map fits
	local whole = math.min(VW / m.w, VH / m.h)
	local px = math.max(whole, VW / span)
	local scale = px * m.w / layer.layerWidth -- the art's pixels to the view's
	local CW, CH = layer.layerWidth * scale, layer.layerHeight * scale
	canvas:SetSize(CW, CH)
	art:Layout(scale)
	local ox, oy = VW / 2 - cx / m.w * CW, VH / 2 - cy / m.h * CH
	-- kept on the map, or centred where the map is smaller than the view
	ox = CW <= VW and (VW - CW) / 2 or math.max(VW - CW, math.min(0, ox))
	oy = CH <= VH and (VH - CH) / 2 or math.max(VH - CH, math.min(0, oy))
	canvas:SetPoint("TOPLEFT", view, "TOPLEFT", ox, -oy)
	art:Cull(-ox / CW, -oy / CH, (VW - ox) / CW, (VH - oy) / CH)
	local function at(x, y) return x / m.w * CW, y / m.h * CH end
	local nd, np = 0, 0
	local function disc(p, colour)
		nd = nd + 1
		local t = texture(discs, nd, "BORDER")
		t:SetTexture(DISC)
		t:SetVertexColor(unpack(colour))
		local x, y = at(p.x, p.y)
		local r = math.max(p.r / m.w * CW, 2)
		t:SetSize(2 * r, 2 * r)
		t:ClearAllPoints()
		t:SetPoint("CENTER", canvas, "TOPLEFT", x, -y)
	end
	local function pin(x, y)
		np = np + 1
		local t = texture(pins, np)
		if WC.HasAtlas(atlas) then t:SetAtlas(atlas) else t:SetColorTexture(S.BRONZE_LIT[1], S.BRONZE_LIT[2], S.BRONZE_LIT[3], 0.95) end
		t:SetSize(PIN, PIN)
		t:ClearAllPoints()
		t:SetPoint("CENTER", canvas, "TOPLEFT", x, -y)
	end
	if placed then
		for _, p in ipairs(placed.areas) do disc(p, AREA) end
		for _, p in ipairs(placed.patches or {}) do disc(p, ROAM) end
		for _, p in ipairs(placed.spots) do pin(at(p.x, p.y)) end
		if placed.patches then
			local p = placed.patches[1]
			local x, y = at(p.x, p.y - p.r)
			pin(x, y)
		end
	end
	hideFrom(discs, nd)
	hideFrom(pins, np)
	shownOn = { map = map, m = m, CW = CW, CH = CH }
	drawArrow()
end

-- an item's name in its quality's colour, its ID while the game has not sent it
local function itemName(id)
	local name = C_Item.GetItemNameByID(id)
	if not name then
		C_Item.RequestLoadItemDataByID(id)
		return "Item " .. id
	end
	local colour = ITEM_QUALITY_COLORS[C_Item.GetItemQualityByID(id) or 1]
	return colour and (colour.hex .. name .. "|r") or name
end
local function money(copper) return C_CurrencyInfo.GetCoinTextureString(math.floor(copper + 0.5)) end
local function day(t) return t and t > 0 and date("%b %d", t) or "" end
local function questTitle(q) return C_QuestLog.GetTitleForQuestID(q) or ("Quest %d"):format(q) end
local function pct(x) return x >= 0.1 and ("%.0f%%"):format(100 * x) or ("%.1f%%"):format(100 * x) end

-- the entry's details as a ledger's doc
local function docOf(row, map)
	local e = row.e
	local sections = {}
	local function section(label, right, out)
		if #out > 0 then sections[#sections + 1] = { label = label, right = right or "", rows = out } end
	end
	local gaps = {}
	for _, g in ipairs(gapsOf(e, e.maps[map or 0] and placeOf(e, map) or nil)) do gaps[#gaps + 1] = { texture = NO_ICON, name = g.words, count = "", worth = "" } end
	section("Open", nil, gaps)
	if e.vendor then
		local out = {}
		for _, r in ipairs(e.vendor.rows) do
			local count = (r.stock and r.stock >= 0) and ("%d in stock"):format(r.stock) or ""
			if r.stack and r.stack > 1 then count = ("x%d %s"):format(r.stack, count) end
			out[#out + 1] = { texture = C_Item.GetItemIconByID(r.item) or NO_ICON, quality = C_Item.GetItemQualityByID(r.item),
				name = itemName(r.item), count = count, worth = (r.price or 0) > 0 and money(r.price) or "" }
		end
		section("Sells", ("%s, %s"):format(REACTION[e.vendor.reaction or 0] or "", day(e.vendor.time)), out)
	end
	if e.trainer then
		local out = {}
		for _, r in ipairs(e.trainer.rows) do
			out[#out + 1] = { texture = C_Spell.GetSpellTexture(r.spell) or NO_ICON, name = C_Spell.GetSpellName(r.spell) or ("Spell %d"):format(r.spell),
				count = r.level and r.level > 0 and ("level %d"):format(r.level) or "", worth = (r.cost or 0) > 0 and money(r.cost) or "" }
		end
		section("Teaches", ("%s, %s"):format(REACTION[e.trainer.reaction or 0] or "", day(e.trainer.time)), out)
	end
	if e.npc then
		local out = {}
		local quests = {}
		for q in pairs(e.offers) do quests[#quests + 1] = q end
		table.sort(quests)
		for _, q in ipairs(quests) do
			out[#out + 1] = { texture = NO_ICON, name = questTitle(q), count = STATE[e.offers[q]] or "", worth = "" }
		end
		quests = {}
		for q in pairs(e.handins) do quests[#quests + 1] = q end
		table.sort(quests)
		for _, q in ipairs(quests) do
			out[#out + 1] = { texture = NO_ICON, name = questTitle(q), count = "handed in", worth = day(e.handins[q]) }
		end
		section("Quests", nil, out)
		out = {}
		for what, t in pairs(e.windows) do
			if SERVICE[what] then out[#out + 1] = { name = SERVICE[what], count = "", worth = day(t) } end
		end
		table.sort(out, function(a, b) return a.name < b.name end)
		section("Services", nil, out)
		local D = WC.LootData
		local mob = D and D.Mob and D.Mob(e.npc)
		if mob and mob.sections and mob.sections[1] then
			local s = mob.sections[1]
			out = {}
			if s.coin and s.coin > 0 then out[1] = { texture = COIN_ICON, name = "Coin", count = "", worth = money(s.coin) } end
			for _, d in ipairs(s.drops or {}) do
				out[#out + 1] = { texture = C_Item.GetItemIconByID(d.id) or NO_ICON, quality = C_Item.GetItemQualityByID(d.id),
					name = itemName(d.id), count = ("%s  (%d of %d)"):format(pct(d.n / math.max(1, s.times)), d.n, s.times), worth = "" }
			end
			section("Drops", ("%d corpses"):format(s.times), out)
		end
	end
	local seen = {}
	for m, t in pairs(e.maps) do seen[#seen + 1] = { name = zoneName(m), count = "", worth = day(t), t = t } end
	table.sort(seen, function(a, b) return a.t > b.t end)
	section("Seen in", nil, seen)
	local big = row.dist and yards(row.dist) or nil
	return { title = row.name, sub = about(e), big = big, inset = MAP_H, place = function(top, h)
		mini:ClearAllPoints()
		mini:SetPoint("TOPLEFT", detail, "TOPLEFT", 0, top - 6)
		mini:SetSize(detail:GetWidth(), h - 12)
	end, sections = sections }
end

-- the nav provider's arrow and the pins provider's pin at where the entry stands, or let go
local function letGo()
	if not aimedAt then return end
	aimedAt = nil
	if WC.Has("nav", "release") then WC.Use("nav").release() end
	if WC.Has("pins", "clear") then WC.Use("pins").clear(PIN_LAYER) end
end
local function aimAt(row, map)
	local placed = map and placeOf(row.e, map)
	local m = map and C.Map(map)
	if not (placed and m) then return end
	local _, px, py = player()
	local best, bx, by
	for _, l in ipairs({ placed.spots, placed.areas, placed.patches or {} }) do
		for _, p in ipairs(l) do
			local d = px and math.sqrt((p.x - px) ^ 2 + (p.y - py) ^ 2) or 0
			if not best or d < best then best, bx, by = d, p.x, p.y end
		end
	end
	if not bx then return end
	local x, y = bx / m.w * 100, by / m.h * 100
	if WC.Has("nav", "aim") then WC.Use("nav").aim(map, x, y, row.name) end
	if WC.Has("pins", "set") then WC.Use("pins").set(PIN_LAYER, { { map = map, x = x, y = y, label = row.name } }) end
	aimedAt = row.key
end
local function canAim() return WC.Has("nav", "aim") or WC.Has("pins", "set") end

local shownRows, shownMap = {}, nil
local function chosenOf()
	for _, r in ipairs(shownRows) do
		if r.key == chosen then return r end
	end
end

-- the map the details show: the player's in near you, else where it was last seen
local function mapFor(row) return here and shownMap or lastMap(row.e) end

draw = function()
	if not page:IsVisible() then return end
	views:Paint(kind)
	local map
	shownRows, map = entries()
	shownMap = map
	local k = B.KINDS[kind]
	list.header:SetText(here and ("%s near you"):format(k.name) or ("%s everywhere"):format(k.name))
	local found = chosenOf() or shownRows[1]
	chosen = found and found.key
	chosenRow = nil
	for i, r in ipairs(shownRows) do
		local b = rows:Row(i)
		b.entry = r
		b:SetLines(r.name, S.GREY .. r.line .. "|r")
		b:SetChosen(r.key == chosen)
		if r.key == chosen then chosenRow = b end
	end
	content:SetHeight(math.max(1, -rows:Lay(#shownRows, 0, 2)))
	drawChosen(found)
	drawnAt, drawnMap = version, map
	drawnX, drawnY = select(2, player())
end
draw = WC.Perf.Wrap("Compendium list", draw)

drawChosen = function(found)
	ledger:Clear()
	if detail:GetWidth() < 10 or detail:GetHeight() < 10 then return end
	if not found then
		noMap()
		local words = not C.Ready() and "Reading your journal" or here and "Nothing of this kind seen here yet" or "Nothing of this kind seen yet"
		ledger:Text(0, -2, S.GREY .. words .. "|r", "GameFontNormalLarge", detail:GetWidth())
		return
	end
	local map = mapFor(found)
	ledger:Draw(docOf(found, map))
	drawMap(found.e, map, (found.e.gather and NODES[found.e.gather]) or ATLAS[B.KINDS[kind].key])
end

-- on the cursor only the lit row, the details and the map change
local function hover(r, b)
	if chosen == r.key then return end
	if chosenRow then chosenRow:SetChosen(false) end
	chosen, chosenRow = r.key, b
	b:SetChosen(true)
	drawChosen(r)
end

local function setView(i)
	kind = (i - 1) % #B.KINDS + 1
	chosen = nil
	draw()
	if page:IsVisible() then WC.Window.AimPage() end
end

local function build(p)
	page = p
	local names = {}
	for i, k in ipairs(B.KINDS) do names[i] = k.name end
	views = WC.Window.Views(p, names, setView)
	local parts = S.ListPage(views.body, LIST, HEAD, function() draw() end)
	list, content, detail = parts.list, parts.content, parts.detail
	ledger = S.Ledger(detail)
	rows = S.List(content, hover, hover)
	-- the details' map, over the ledger's stone, in a bark rim as Explore's
	mini = CreateFrame("Frame", nil, detail)
	mini:SetFrameLevel(detail:GetFrameLevel() + 5)
	mini:Hide()
	view = CreateFrame("Frame", nil, mini)
	view:SetAllPoints()
	view:SetClipsChildren(true)
	canvas = CreateFrame("Frame", nil, view)
	canvas:SetSize(1, 1)
	local artFrame = CreateFrame("Frame", nil, canvas)
	artFrame:SetAllPoints()
	art = C.MapArt.New(artFrame)
	marks = CreateFrame("Frame", nil, canvas)
	marks:SetAllPoints()
	marks:SetFrameLevel(artFrame:GetFrameLevel() + 1)
	arrow = marks:CreateTexture(nil, "OVERLAY")
	if C_Texture.GetAtlasInfo("UI-WorldMapArrow") then arrow:SetAtlas("UI-WorldMapArrow") else arrow:SetTexture([[Interface\Minimap\MinimapArrow]]) end
	arrow:SetSize(ARROW, ARROW)
	local rim = CreateFrame("Frame", nil, mini)
	rim:SetAllPoints()
	rim:SetFrameLevel(mini:GetFrameLevel() + 10)
	S.BarkRim(rim, -3, -3, -3, -3)
	WC.MarkIgnored(mini)
	mini:SetScript("OnSizeChanged", function() if chosen then drawChosen(chosenOf()) end end)
end

WC.Companion.AddTab("Compendium", function(p)
	build(p) -- while hidden, where making frames costs the cursor nothing
	p.pad = {
		step = function(dir) setView(kind + dir) end,
		spot = detail,
		spotCentre = true, -- the button centred on the foot plate
		square = function()
			local r = chosenOf()
			if not r then return end
			if aimedAt == r.key then letGo() else aimAt(r, mapFor(r)) end
			draw()
		end,
		squareLabel = function()
			local r = chosenOf()
			if not (r and canAim() and placeOf(r.e, mapFor(r) or 0)) then return nil end
			return aimedAt == r.key and "Stop aiming" or "Aim here"
		end,
		menu = function()
			return { { here and "Everywhere" or "Near you", function()
				here = not here
				chosen = nil
				draw()
			end } }
		end,
		first = function() return chosenRow end,
	}
	-- while shown: the arrow as the player moves and turns; the list again when what Harvest saw
	-- changed, the player's map did, or near you the player walked MOVED yards
	local since = 0
	local solved = false
	p:SetScript("OnUpdate", function(_, elapsed)
		drawArrow()
		solved = solve() or solved
		since = since + elapsed
		if since < 0.5 then return end
		since = 0
		local map, x, y = player()
		local walked = here and x and drawnX and math.sqrt((x - drawnX) ^ 2 + (y - drawnY) ^ 2) >= MOVED
		if drawnAt ~= version or map ~= drawnMap or walked or solved then
			solved = false
			draw()
		end
	end)
	p:HookScript("OnShow", function()
		C.Read()
		draw()
	end)
end)
