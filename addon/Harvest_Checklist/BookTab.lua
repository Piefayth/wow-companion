-- The Compendium tab in the Companion window: what Harvest saw, browsed as lists (Book.lua's
-- rules; the player, 2026-12-04: "nearby vendors, their ranges, what they sell, etc", "just
-- needs to be nice and browsable", "the map should go to what you're looking at"). A row of
-- views along the top, one per list (Vendors, Trainers, Quest givers, Services, Creatures,
-- Objects: B.KINDS; a view with nothing in it dimmed), each one list down the left
-- (WC.Style.ListPage): what was seen on the player's map, nearest first, then every other zone
-- where some was seen as a heading that opens and closes (cross, a click), as the Loot tab's
-- zones do. A row says what the thing is, not only its name: a vendor's wares by kind, a
-- trainer's lessons, a giver's quests as they stand for this character, the service an NPC or a
-- mailbox gives, a creature's levels and kills, a node by what it gave; a bronze mark at its
-- right when a visit would tell something its records leave open.
-- The order is taken when the tab shows, the view or the player's map changes, and once the map's
-- places are solved; until then the list says it is finding them, never showing a passing order.
-- Distances update in place under a still order, so a row stays under the thumb.
-- The chosen entry's details beside it as a ledger (Style.Ledger): its name, what it is and where
-- (a spot's yards, an area's near and far edges, where it roams), a map at the head's right, then
-- what it sells, teaches, offers and takes, the services it gave, its drops (WoW Companion: Loot's
-- tallies, when loaded), what a node gave, the zones it was seen in, and last what a visit would
-- still tell ("Still to learn"). The ledger scrolls, and the controller's cursor goes into it:
-- cross on an entry puts Blizzard's cursor on its first row, each row a stop with its item's,
-- spell's or quest's tooltip, the ledger scrolling a row at a time as the cursor reaches its
-- edge; cross on a row is back to the entry in the list. No key of the page's own: cross is
-- Blizzard's press, the d-pad its cursor's, left and right the views (pad.step).
-- The map holds still while the cursor walks the list: the zone round the player and the list's
-- things (never enlarged past the art's own pixels), each row's spot a dim pin, the chosen one
-- lit with where it may stand (an area's gold disc, where it roams in blue), and the player's
-- arrow; a thing of another zone shows that zone whole. Square (the page's button) aims the one
-- aim (WC.Aim, shared with Explore and Loot) at the chosen thing's nearest spot, never at an
-- area's middle (where nothing need stand), and the aim lets go when the player reaches it (a
-- window of it, a kill, a loot). Only Harvest's records: nothing of a database (the player:
-- "leave db out in first pass"); a creature stands where T.Places puts it with no database spawn,
-- an object where the player stood as it was opened. Drawn only while shown; a record redraws
-- only what it changed.
if not (WC.Companion and WC.Companion.AddTab) then return end

local C = HarvestChecklist
local B, T = C.Book, C.QuestionRules
local S = WC.Style
local LIST, HEAD = 250, 30
local HEAD_H = 118      -- the details' head: name, what it is, where, and the map beside them
local MAP_W = 230       -- the head's map at most this wide (and at most ASIDE of the details')
local ASIDE = 0.45
local MARGIN = 40       -- yards round the player and the list's things that the map shows
local PIN, DIM_PIN, ARROW = 16, 10, 18
local NO_ICON, COIN_ICON = 134400, 133784
local QUEST_ICON = [[Interface\GossipFrame\AvailableQuestIcon]]
local READY_ICON = [[Interface\GossipFrame\ActiveQuestIcon]]
local MARK = [[Interface\GossipFrame\ActiveQuestIcon]] -- a row's "a visit would tell more": the game's open question
local DISC = [[Interface\CharacterFrame\TempPortraitAlphaMask]] -- a white disc (Blizzard's portrait mask)
local AREA = { 0.95, 0.8, 0.45, 0.22 } -- where a creature may stand: Explore's colours
local ROAM = { 0.55, 0.75, 1, 0.16 } -- where it roams
-- each list's pin, the map's own icons (Explore's PINS)
local ATLAS = { vendor = "crosshair_buy_32", trainer = "crosshair_trainer_32", giver = "questnormal",
	service = "chatballon", creature = "vignettekill", object = "vignetteloot" }
local NODES = { [182] = "professions_tracking_herb", [186] = "professions_tracking_ore" }
local NODE_WORDS = { [182] = "Herb", [186] = "Ore" }
local REACTION = { "hated", "hostile", "unfriendly", "neutral", "friendly", "honored", "revered", "exalted" }
local CLASS = { elite = "elite", rare = "rare", rareelite = "rare elite", worldboss = "boss", minus = "weak" }
-- the game's interaction windows by the name Harvest writes (Units.lua), in words
local SERVICE = { banker = "Banker", taxiNode = "Flight master", binder = "Innkeeper", mailInfo = "Mailbox",
	auctioneer = "Auctioneer", stableMaster = "Stable master", battleMaster = "Battlemaster", guildBanker = "Guild bank",
	registrar = "Guild registrar", petitionVendor = "Charters", guildTabardVendor = "Guild tabards",
	talentMaster = "Talents", spiritHealer = "Spirit healer", areaSpiritHealer = "Spirit healer",
	transmogrifier = "Transmogrifier", characterBanker = "Banker", accountBanker = "Warband bank" }
-- what fills an empty list, by its key
local FILL = { vendor = "Open a vendor's shop and it appears here.", trainer = "Open a trainer's lessons and it appears here.",
	giver = "Talk to a quest giver and it appears here.", service = "Use a banker, flight master, innkeeper or mailbox and it appears here.",
	creature = "Creatures you see appear here.", object = "Herbs, ore and chests you open appear here." }
-- the records that say the player reached a thing: the aim at it lets go
local REACHED = { dialog = true, vendor = true, trainer = true, offer = true, handin = true, kill = true, loot = true }
local hidden = issecretvalue or function() return false end

local book = B.Facts()
local version = 0           -- counts every change of what Harvest saw
local changed = {}          -- entry key -> true: changed since the details were drawn
local places, placeKeys = {}, {} -- npc:map -> T.Places' answer; npc -> { key, ... } cached for it
local function keyOf(e) return (e.npc and "npc:" .. e.npc) or "object:" .. e.object end
C.OnRecord(function(rec, time)
	local kind, id = B.Add(book, rec, time)
	if not kind then return end
	version = version + 1
	local key = kind .. ":" .. id
	changed[key] = true
	if kind == "npc" then
		for _, k in ipairs(placeKeys[id] or {}) do places[k] = nil end
		placeKeys[id] = nil
	end
	if REACHED[rec.kind] and WC.Aim.Holds("compendium", key) then WC.Aim.Release("compendium") end
end)

local page, list, content, detail, rows, ledger, views
local mini, view, canvas, art, marks, mapNote -- the head's map: its frame, the view clipped, the canvas moved under it
local pins, discs = {}, {}
local arrow
local kind = 1               -- the view shown (B.KINDS')
local opened = {}            -- uiMapID -> true: another zone's heading opened
local chosen, chosenRow      -- the chosen row's key and button
local shownRows = {}         -- the rows as drawn
local order                  -- { kind, map, rank = { key -> n } }: the order held
local drawnAt, drawnMap, drawnX, drawnY -- what the list was drawn at: the version, the player's map and place
local shownOn                -- the map as drawn: { map, m, CW, CH }
local MOVED = 10             -- yards the player walks before the distances are drawn again
local draw, drawChosen

-- Where entry e stands on map: T.Places' answer for a creature, the points the player opened an
-- object from for one; nil when it has none there. A creature's is solved once and kept until a
-- record of it comes (C.OnRecord above). Unsolved ones are queued and solved a few milliseconds a
-- frame (BUDGET: the first solves of a crowded map's creatures took 420 ms in Lua 5.1 on
-- Orgrimmar's journal, 2026-12-04; once solved, 6 ms); placeOf(e, map, true) queues one and
-- says it is pending (nil, true).
local BUDGET = 4 -- milliseconds a frame
local queue, queued = {}, {} -- { e, map, key } to solve, oldest first; key -> true while queued
local function placeOf(e, map, later)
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
-- the queue solved for a few milliseconds; true when it emptied in this call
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
	return #queue == 0
end

-- an item's name in its quality's colour; nil while the game has not sent it (asked for)
local function itemName(id)
	local name = C_Item.GetItemNameByID(id)
	if not name then
		C_Item.RequestLoadItemDataByID(id)
		return nil
	end
	local colour = ITEM_QUALITY_COLORS[C_Item.GetItemQualityByID(id) or 1]
	return colour and (colour.hex .. name .. "|r") or name
end
local function questTitle(q)
	local title = C_QuestLog.GetTitleForQuestID(q)
	if title then return title end
	if C_QuestLog.RequestLoadQuestByID then C_QuestLog.RequestLoadQuestByID(q) end
	return "A quest the game has not sent yet"
end

local function nameOf(e)
	if e.npc then return C.NpcName(e.npc) end
	-- an object by what it gave most (a herb node by its herb), else what it is
	local best, most
	for item, n in pairs(e.gave) do
		if not most or n > most or (n == most and item < best) then best, most = item, n end
	end
	local services = B.Services(e)
	if services[1] then return SERVICE[services[1]] or "Service" end
	local name = best and C_Item.GetItemNameByID(best)
	if not name and best then C_Item.RequestLoadItemDataByID(best) end
	if name and e.gather then return ("%s (%s)"):format(name, NODE_WORDS[e.gather]:lower()) end
	return name or NODE_WORDS[e.gather] or "Treasure"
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

-- the player's map and place on it in yards (nil while the game hides it)
local function player()
	local map = C_Map.GetBestMapForUnit("player")
	if not map or hidden(map) then return nil end
	local m = C.Map(map)
	local pos = m and C_Map.GetPlayerMapPosition(map, "player")
	if not pos or hidden(pos.x) or hidden(pos.y) then return map end
	return map, pos.x * m.w, pos.y * m.h
end

local function yards(d) return ("%d yd"):format(math.floor(d + 0.5)) end
local function day(t)
	if not (t and t > 0) then return "" end
	return date("%b ", t) .. tonumber(date("%d", t))
end
local function money(copper) return C_CurrencyInfo.GetCoinTextureString(math.floor(copper + 0.5)) end
local function pct(x) return x >= 0.1 and ("%.0f%%"):format(100 * x) or ("%.1f%%"):format(100 * x) end
local function join(parts, sep)
	local out = {}
	for _, p in pairs(parts) do if p and p ~= "" then out[#out + 1] = p end end
	return table.concat(out, sep or " · ")
end

local function levels(e)
	if not e.level then return nil end
	return e.level.lo == e.level.hi and ("level %d"):format(e.level.lo) or ("level %d-%d"):format(e.level.lo, e.level.hi)
end

-- where it stands from the player, short (a row) or whole (the head)
local function whereWords(placed, x, y, whole)
	local k, near, far = B.Place(placed, x, y)
	if k == "spot" then
		if not near then return whole and "Its spot is known" or "spot known" end
		return whole and ("%s away"):format(yards(near)) or yards(near)
	elseif k == "area" then
		if not near then return whole and "Somewhere in the gold circle" or "somewhere near" end
		return whole and ("%d-%d yd away, in the gold circle"):format(math.floor(near + 0.5), math.floor(far + 0.5))
			or ("%d-%d yd"):format(math.floor(near + 0.5), math.floor(far + 0.5))
	elseif k == "roams" then
		if not near then return whole and "Roams the blue patches" or "roams" end
		return whole and ("Roams the blue patches, %s away"):format(yards(near)) or ("roams, %s"):format(yards(near))
	end
	return whole and "Its spot is not known yet" or "spot not known"
end

-- a vendor's wares in a few words: how many, and the kind most of them are (the item class)
local function wares(e)
	if not e.vendor then return "wares not read" end
	local n, kinds, order2 = #e.vendor.rows, {}, {}
	for _, r in ipairs(e.vendor.rows) do
		local _, class = C_Item.GetItemInfoInstant(r.item)
		if class then
			if not kinds[class] then order2[#order2 + 1] = class end
			kinds[class] = (kinds[class] or 0) + 1
		end
	end
	table.sort(order2, function(a, b) if kinds[a] ~= kinds[b] then return kinds[a] > kinds[b] end return a < b end)
	local head = n == 1 and "1 ware" or ("%d wares"):format(n)
	if #order2 == 0 then return head end
	return ("%s: %s"):format(head, order2[1])
end

-- a giver's quests as they stand for this character: what it offers still, what is in the log, ready
local function questState(q)
	if C_QuestLog.IsQuestFlaggedCompleted(q) then return "done" end
	if C_QuestLog.ReadyForTurnIn and C_QuestLog.ReadyForTurnIn(q) then return "ready" end
	if C_QuestLog.IsOnQuest and C_QuestLog.IsOnQuest(q) then return "log" end
	return "offered"
end
local function quests(e)
	local n = { offered = 0, ready = 0 }
	for q in pairs(e.offers) do
		local s = questState(q)
		if n[s] then n[s] = n[s] + 1 end
	end
	for q in pairs(e.handins) do
		if not e.offers[q] and questState(q) == "ready" then n.ready = n.ready + 1 end
	end
	-- what the player can act on there: quests to take, and to hand in (those in the log are on its page)
	return join({ n.offered > 0 and ("%d new"):format(n.offered) or nil, n.ready > 0 and ("%d ready"):format(n.ready) or nil }, ", ")
end

-- what the row's second line says of the thing itself, by the list
local function says(e, k)
	if k == "vendor" then return wares(e) end
	if k == "trainer" then return e.trainer and ("%d lessons"):format(#e.trainer.rows) or "lessons not read" end
	if k == "giver" then return quests(e) end
	if k == "creature" then
		return join({ levels(e), e.kills > 0 and ("%d killed"):format(e.kills) or nil }, ", ")
	end
	if k == "object" then return e.opened == 1 and "opened once" or ("opened %d times"):format(e.opened) end
	return ""
end

-- the rows of the list: the player's map's things, then every other zone's heading and, opened,
-- its things. Each row { key, e?, name, line, map, zone? (a heading's map), n? (its count) }.
-- A service is a row per service a thing gave.
local function rowsOf(k, e, map, here, px, py)
	local name = nameOf(e)
	local placed, pending
	if here then placed, pending = placeOf(e, map, true) end
	local where = here and (pending and "" or whereWords(placed, px, py)) or nil
	local mark = #B.Gaps(e, placed) > 0
	if k.key == "service" then
		local out = {}
		for _, what in ipairs(B.Services(e)) do
			out[#out + 1] = { key = keyOf(e) .. ":" .. what, e = e, name = SERVICE[what] or what, map = map, mark = mark,
				line = join({ e.npc and name or nil, where }), placed = placed, pending = pending }
		end
		return out
	end
	return { { key = keyOf(e), e = e, name = name, map = map, mark = mark, line = join({ where, says(e, k.key) }), placed = placed,
		pending = pending } }
end

local function entries()
	local k = B.KINDS[kind]
	local map, px, py = player()
	local here, zones, pending = {}, {}, false
	for _, e in ipairs(B.List(book, k.key)) do
		if map and e.maps[map] then
			for _, r in ipairs(rowsOf(k, e, map, true, px, py)) do
				pending = pending or r.pending
				r.dist = r.placed and px and B.Distance(r.placed, px, py) or nil
				here[#here + 1] = r
			end
		else
			local at = lastMap(e)
			if at then
				local z = zones[at] or { map = at, rows = {} }
				zones[at] = z
				for _, r in ipairs(rowsOf(k, e, at, false)) do z.rows[#z.rows + 1] = r end
			end
		end
	end
	-- the order: taken anew when it is not this view's and map's, or the places were pending
	if not pending and not (order and order.kind == kind and order.map == map and not order.pending) then
		table.sort(here, function(a, b)
			if (a.dist ~= nil) ~= (b.dist ~= nil) then return a.dist ~= nil end
			if a.dist and a.dist ~= b.dist then return a.dist < b.dist end
			if a.name ~= b.name then return a.name < b.name end
			return a.key < b.key
		end)
		local rank = {}
		for i, r in ipairs(here) do rank[r.key] = i end
		order = { kind = kind, map = map, rank = rank, taken = true }
	elseif pending then
		order = { kind = kind, map = map, rank = {}, pending = true }
	end
	-- held: the ranks taken, a thing new since after them by name
	local rank = order.rank
	table.sort(here, function(a, b)
		local ra, rb = rank[a.key], rank[b.key]
		if (ra ~= nil) ~= (rb ~= nil) then return ra ~= nil end
		if ra and ra ~= rb then return ra < rb end
		if a.name ~= b.name then return a.name < b.name end
		return a.key < b.key
	end)
	local out = {}
	if not pending then
		for _, r in ipairs(here) do out[#out + 1] = r end
	end
	local zs = {}
	for _, z in pairs(zones) do zs[#zs + 1] = z end
	for _, z in ipairs(zs) do z.name = zoneName(z.map) end
	table.sort(zs, function(a, b) if a.name ~= b.name then return a.name < b.name end return a.map < b.map end)
	for _, z in ipairs(zs) do
		out[#out + 1] = { key = "zone:" .. z.map, zone = z.map, name = (opened[z.map] and "- " or "+ ") .. z.name,
			line = #z.rows == 1 and "1 seen there" or ("%d seen there"):format(#z.rows) }
		if opened[z.map] then
			table.sort(z.rows, function(a, b) if a.name ~= b.name then return a.name < b.name end return a.key < b.key end)
			for _, r in ipairs(z.rows) do
				r.name = "  " .. r.name
				out[#out + 1] = r
			end
		end
	end
	local taken = order.taken
	order.taken = nil
	return out, map, pending, taken
end

-- The head's map: the zone round the player and the list's things, held still; every row's spot a
-- dim pin, the chosen one lit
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

local function drawArrow()
	local on = shownOn
	if not on then return arrow:Hide() end
	local pmap, ppx, ppy = player()
	if not (pmap == on.map and ppx) then return arrow:Hide() end
	arrow:ClearAllPoints()
	arrow:SetPoint("CENTER", canvas, "TOPLEFT", ppx / on.m.w * on.CW, -ppy / on.m.h * on.CH)
	local facing = GetPlayerFacing()
	arrow:SetRotation(facing and not hidden(facing) and facing or 0)
	arrow:Show()
end

local function noMap()
	mini:Hide()
	shownOn = nil
	hideFrom(discs, 0)
	hideFrom(pins, 0)
	arrow:Hide()
end

-- the view of map that holds box (yards: x0, y0, x1, y1, or nil for the whole map), laid once
local framed -- { map, x0, y0, x1, y1, VW, VH } as last laid
local function frame(map, box)
	local m = C.Map(map)
	local VW, VH = mini:GetWidth(), mini:GetHeight()
	if not m or VW < 10 or VH < 10 then return nil end
	local f = framed
	if f and f.map == map and f.VW == VW and f.VH == VH and ((not box and not f.box) or (box and f.box and box[1] == f.box[1]
		and box[2] == f.box[2] and box[3] == f.box[3] and box[4] == f.box[4])) then
		return shownOn
	end
	local layer = (not f or f.map ~= map) and art:Draw(map) or art.layer
	if not layer then return nil end
	local cx, cy, span
	-- never enlarged past the art's own pixels: at least the span the view shows at one art pixel a pixel
	local least = VW * m.w / layer.layerWidth
	if box then
		cx, cy = (box[1] + box[3]) / 2, (box[2] + box[4]) / 2
		span = math.max(least, box[3] - box[1], (box[4] - box[2]) * VW / VH)
	else
		cx, cy, span = m.w / 2, m.h / 2, m.w
	end
	local whole = math.min(VW / m.w, VH / m.h)
	local px = math.max(whole, VW / span)
	local scale = px * m.w / layer.layerWidth
	local CW, CH = layer.layerWidth * scale, layer.layerHeight * scale
	canvas:SetSize(CW, CH)
	art:Layout(scale)
	local ox, oy = VW / 2 - cx / m.w * CW, VH / 2 - cy / m.h * CH
	ox = CW <= VW and (VW - CW) / 2 or math.max(VW - CW, math.min(0, ox))
	oy = CH <= VH and (VH - CH) / 2 or math.max(VH - CH, math.min(0, oy))
	canvas:ClearAllPoints()
	canvas:SetPoint("TOPLEFT", view, "TOPLEFT", ox, -oy)
	art:Cull(-ox / CW, -oy / CH, (VW - ox) / CW, (VH - oy) / CH)
	framed = { map = map, box = box, VW = VW, VH = VH }
	shownOn = { map = map, m = m, CW = CW, CH = CH }
	return shownOn
end

-- the map for the rows drawn and the chosen one: the player's zone round them, else the chosen's zone
local function drawMap(found)
	local pmap, px, py = player()
	local map = found and found.map or pmap
	local on = map and map == pmap
	local box
	if on then
		local x0, y0, x1, y1
		local function take(x, y, r)
			x0, y0 = math.min(x0 or x - r, x - r), math.min(y0 or y - r, y - r)
			x1, y1 = math.max(x1 or x + r, x + r), math.max(y1 or y + r, y + r)
		end
		if px then take(px, py, MARGIN) end
		for _, r in ipairs(shownRows) do
			if r.map == map and r.placed then
				for _, p in ipairs(r.placed.spots) do take(p.x, p.y, MARGIN) end
			end
		end
		if found and found.placed then
			for _, l in ipairs({ found.placed.areas, found.placed.patches or {} }) do
				for _, p in ipairs(l) do take(p.x, p.y, p.r) end
			end
		end
		if x0 then
			-- whole yards, so a box that did not change lays nothing again
			box = { math.floor(x0), math.floor(y0), math.ceil(x1), math.ceil(y1) }
		end
	end
	local f = map and frame(map, box)
	if not f then return noMap() end
	mini:Show()
	local m = f.m
	local function at(x, y) return x / m.w * f.CW, y / m.h * f.CH end
	local nd, np = 0, 0
	local function disc(p, colour)
		nd = nd + 1
		local t = texture(discs, nd, "BORDER")
		t:SetTexture(DISC)
		t:SetVertexColor(unpack(colour))
		local x, y = at(p.x, p.y)
		local r = math.max(p.r / m.w * f.CW, 2)
		t:SetSize(2 * r, 2 * r)
		t:ClearAllPoints()
		t:SetPoint("CENTER", canvas, "TOPLEFT", x, -y)
	end
	local function pin(x, y, atlas, lit)
		np = np + 1
		local t = texture(pins, np, lit and "OVERLAY" or "ARTWORK")
		if WC.HasAtlas(atlas) then t:SetAtlas(atlas) else t:SetColorTexture(S.BRONZE_LIT[1], S.BRONZE_LIT[2], S.BRONZE_LIT[3], 0.95) end
		local size = lit and PIN or DIM_PIN
		t:SetSize(size, size)
		t:SetAlpha(lit and 1 or 0.55)
		t:ClearAllPoints()
		t:SetPoint("CENTER", canvas, "TOPLEFT", x, -y)
	end
	local function atlasOf(r) return (r.e.gather and NODES[r.e.gather]) or ATLAS[B.KINDS[kind].key] end
	-- the list's things on this map, dim, the chosen one apart
	for _, r in ipairs(shownRows) do
		if r.e and r.map == map and r.placed and not (found and r.e == found.e) then
			for _, p in ipairs(r.placed.spots) do
				local x, y = at(p.x, p.y)
				pin(x, y, atlasOf(r), false)
			end
		end
	end
	local placed = found and found.e and (found.placed or placeOf(found.e, map))
	if placed then
		for _, p in ipairs(placed.areas) do disc(p, AREA) end
		for _, p in ipairs(placed.patches or {}) do disc(p, ROAM) end
		for _, p in ipairs(placed.spots) do
			local x, y = at(p.x, p.y)
			pin(x, y, atlasOf(found), true)
		end
		if placed.patches then
			local p = placed.patches[1]
			local x, y = at(p.x, p.y - p.r)
			pin(x, y, atlasOf(found), true)
		end
	end
	hideFrom(discs, nd)
	hideFrom(pins, np)
	mapNote:SetText(found and found.e and not placed and S.GREY .. "Its spot is not known yet|r" or "")
	drawArrow()
end

-- The details: a ledger whose rows are the cursor's stops
local stops = {}   -- the buttons over the ledger's rows, reused
local nStops = 0
local detailStart = 1
local detailRows -- the rows drawn: index -> { stop, row }
local detailLast, detailTotal = 0, 0
local found      -- the chosen row as drawn (the lit one: the cursor's, else the first)

local function tooltip(stop)
	local r = stop.row
	if not (r and r.link) then return GameTooltip:Hide() end
	GameTooltip:SetOwner(stop, "ANCHOR_RIGHT")
	local l = r.link
	if l.item then GameTooltip:SetItemByID(l.item)
	elseif l.spell then GameTooltip:SetSpellByID(l.spell)
	elseif l.quest then GameTooltip:SetHyperlink(("quest:%d"):format(l.quest))
	elseif l.text then GameTooltip:SetText(l.text, 1, 1, 1, 1, true) end
	GameTooltip:Show()
end

local function window() return WC.Companion.window and WC.Companion.window() end

-- the stop holding row index i, after a draw
local function stopOf(i)
	local d = detailRows and detailRows[i]
	return d and d.stop
end

local redrawDetails
-- the cursor on row index i of the details: the ledger moved a row when i is at its edge
local function onStop(stop)
	local i = stop.index
	stop.lit:Show()
	if not WC.Mouse() then
		local want
		if i >= detailLast and detailLast < detailTotal then want = detailStart + 1
		elseif i <= detailStart and detailStart > 1 then want = detailStart - 1 end
		if want then
			detailStart = want
			redrawDetails()
			local s = stopOf(i)
			if s and s ~= stop then
				stop.lit:Hide()
				WC.AimCursor(window(), s)
			end
			return
		end
	end
	tooltip(stop)
end

local function makeStop(n)
	local b = WC.ChildFrame("Button", detail, true)
	b.lit = b:CreateTexture(nil, "BACKGROUND")
	b.lit:SetAllPoints()
	b.lit:SetColorTexture(S.BRONZE_LIT[1], S.BRONZE_LIT[2], S.BRONZE_LIT[3], 0.14)
	b.lit:Hide()
	b:RegisterForClicks("LeftButtonUp")
	b:SetScript("OnEnter", onStop)
	b:SetScript("OnLeave", function(s)
		s.lit:Hide()
		GameTooltip:Hide()
	end)
	-- cross on a row: back to the entry in the list
	b:SetScript("OnClick", function()
		if WC.Mouse() then return end
		if chosenRow then WC.AimCursor(window(), chosenRow) end
	end)
	WC.MarkFocusable(b)
	stops[n] = b
	return b
end

-- the entry's details as a ledger's doc
local function docOf(r)
	local e = r.e
	local sections = {}
	local function section(label, right, out)
		if #out > 0 then sections[#sections + 1] = { label = label, right = right or "", rows = out } end
	end
	local function priced(l) return join({ REACTION[l.reaction or 0] and ("%s prices"):format(REACTION[l.reaction]) or nil, day(l.time) }) end
	if e.vendor then
		local out = {}
		for _, w in ipairs(e.vendor.rows) do
			local count = join({ w.stack and w.stack > 1 and ("x%d"):format(w.stack) or nil,
				(w.stock and w.stock >= 0) and ("%d in stock"):format(w.stock) or nil }, ", ")
			out[#out + 1] = { texture = C_Item.GetItemIconByID(w.item) or NO_ICON, quality = C_Item.GetItemQualityByID(w.item),
				name = itemName(w.item) or "An item the game has not sent yet", count = count,
				worth = (w.price or 0) > 0 and money(w.price) or "", link = { item = w.item } }
		end
		section("Sells", priced(e.vendor), out)
	end
	if e.trainer then
		local out = {}
		for _, w in ipairs(e.trainer.rows) do
			out[#out + 1] = { texture = C_Spell.GetSpellTexture(w.spell) or NO_ICON, name = C_Spell.GetSpellName(w.spell) or "A spell the game has not sent yet",
				count = w.level and w.level > 0 and ("level %d"):format(w.level) or "", worth = (w.cost or 0) > 0 and money(w.cost) or "",
				link = { spell = w.spell } }
		end
		section("Teaches", priced(e.trainer), out)
	end
	if e.npc then
		local out, qs = {}, {}
		for q in pairs(e.offers) do qs[q] = true end
		for q in pairs(e.handins) do qs[q] = true end
		local sorted = {}
		for q in pairs(qs) do sorted[#sorted + 1] = q end
		table.sort(sorted)
		local WORDS = { done = "done", ready = "ready to hand in", log = "in your log", offered = "offered" }
		for _, q in ipairs(sorted) do
			local s = questState(q)
			out[#out + 1] = { texture = s == "ready" and READY_ICON or QUEST_ICON, name = questTitle(q), count = WORDS[s],
				worth = e.handins[q] and ("handed in %s"):format(day(e.handins[q])) or "", link = { quest = q } }
		end
		section("Quests", nil, out)
	end
	local out = {}
	for _, what in ipairs(B.Services(e)) do
		if SERVICE[what] then out[#out + 1] = { name = SERVICE[what], count = "", worth = ("first %s"):format(day(e.windows[what])) } end
	end
	section("Services", nil, out)
	if e.npc then
		local D = WC.LootData
		local mob = D and D.Mob and D.Mob(e.npc)
		local s = mob and mob.sections and mob.sections[1]
		if s then
			out = {}
			if s.coin and s.coin > 0 then out[1] = { texture = COIN_ICON, name = "Coin", count = "", worth = money(s.coin) } end
			for _, d in ipairs(s.drops or {}) do
				out[#out + 1] = { texture = C_Item.GetItemIconByID(d.id) or NO_ICON, quality = C_Item.GetItemQualityByID(d.id),
					name = itemName(d.id) or "An item the game has not sent yet",
					count = ("%s, %d of %d"):format(pct(d.n / math.max(1, s.times)), d.n, s.times), worth = "", link = { item = d.id } }
			end
			section("Drops", s.times == 1 and "from 1 kill" or ("from %d kills"):format(s.times), out)
		end
	else
		out = {}
		local gave = {}
		for item in pairs(e.gave) do gave[#gave + 1] = item end
		table.sort(gave, function(a, b) return e.gave[a] > e.gave[b] or (e.gave[a] == e.gave[b] and a < b) end)
		for _, item in ipairs(gave) do
			out[#out + 1] = { texture = C_Item.GetItemIconByID(item) or NO_ICON, quality = C_Item.GetItemQualityByID(item),
				name = itemName(item) or "An item the game has not sent yet", count = ("%d in all"):format(e.gave[item]), worth = "",
				link = { item = item } }
		end
		section("Gave", e.opened == 1 and "opened once" or ("opened %d times"):format(e.opened), out)
	end
	out = {}
	for m, t in pairs(e.maps) do out[#out + 1] = { name = zoneName(m), count = "", worth = day(t), t = t } end
	table.sort(out, function(a, b) return a.t > b.t end)
	section("Seen in", nil, out)
	local placed = r.map and (r.placed or placeOf(e, r.map))
	out = {}
	for _, g in ipairs(B.Gaps(e, placed)) do out[#out + 1] = { name = g.words, count = "", worth = "", link = { text = g.words } } end
	section("Still to learn", nil, out)

	local pmap, px, py = player()
	local where
	if r.map == pmap then where = whereWords(placed, px, py, true)
	else where = ("Last seen in %s, %s"):format(zoneName(r.map), day(e.maps[r.map])) end
	local about
	if e.npc then
		local reaction = REACTION[e.reaction or 0]
		about = join({ levels(e), CLASS[e.class or ""], reaction, e.attack and reaction ~= "hostile" and reaction ~= "hated" and "can be fought" or nil }, ", ")
	else
		about = says(e, "object")
	end
	local W = detail:GetWidth()
	local aside = math.min(MAP_W, math.floor(W * ASIDE))
	return { title = r.name:gsub("^%s+", ""), sub = about ~= "" and about or nil, big = where, head = HEAD_H, aside = aside,
		place = function(x, top, w, h)
			mini:ClearAllPoints()
			mini:SetPoint("TOPLEFT", detail, "TOPLEFT", x, top)
			mini:SetSize(w, h)
		end,
		sections = sections, start = detailStart,
		onRow = function(i, y, h, row)
			nStops = nStops + 1
			local b = stops[nStops] or makeStop(nStops)
			b.index, b.row = i, row
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", detail, "TOPLEFT", 0, y)
			b:SetSize(W, h)
			b:Show()
			detailRows[i] = { stop = b, row = row }
		end }
end

redrawDetails = function()
	ledger:Clear()
	nStops = 0
	detailRows = {}
	local made = #stops
	if found and found.e then
		detailLast, detailTotal = ledger:Draw(docOf(found))
		drawMap(found)
	end
	for i = nStops + 1, #stops do
		stops[i]:Hide()
		stops[i].row = nil
	end
	if #stops > made then WC.RereadCursor(detail) end
end

drawChosen = function(r)
	found = r
	detailStart = 1
	if detail:GetWidth() < 10 or detail:GetHeight() < 10 then return end
	if r and r.e then return redrawDetails() end
	ledger:Clear()
	for i = 1, #stops do stops[i]:Hide() end
	if r and r.zone then
		noMap()
		ledger:Text(0, -2, r.name:gsub("^[-+] ", ""), "GameFontNormalLarge", detail:GetWidth()):SetTextColor(unpack(S.NAME_LIT))
		ledger:Text(0, -30, S.GREY .. "Press to open or close this zone.|r", "GameFontHighlightSmall", detail:GetWidth())
		return
	end
	drawMap(nil)
	local k = B.KINDS[kind]
	local map = player()
	local words = not C.Ready() and "Reading your journal" or ("No %s seen in %s yet. %s"):format(k.name:lower(), zoneName(map), FILL[k.key])
	ledger:Text(0, -2, S.GREY .. words .. "|r", "GameFontNormal", detail:GetWidth())
end

local rowMarks = {} -- row button -> its mark
local function chosenOf()
	for _, r in ipairs(shownRows) do
		if r.key == chosen then return r end
	end
end

draw = function()
	if not page:IsVisible() then return end
	local dim = {}
	for i, k in ipairs(B.KINDS) do dim[i] = #B.List(book, k.key) == 0 end
	views:Paint(kind, dim)
	local map, pending, taken
	shownRows, map, pending, taken = entries()
	-- an order taken anew: the nearest is the one lit, and the cursor goes to it
	if taken then chosen = nil end
	local k = B.KINDS[kind]
	local zone = map and zoneName(map) or "this place"
	list.header:SetText(pending and S.GREY .. "Finding where things stand|r" or ("%s in %s"):format(k.name, zone))
	local r0 = chosenOf() or shownRows[1]
	chosenRow = nil
	for i, r in ipairs(shownRows) do
		local b = rows:Row(i)
		b.entry = r
		b:SetLines(r.name, S.GREY .. (r.line ~= "" and r.line or " ") .. "|r")
		b:SetChosen(r0 ~= nil and r.key == r0.key)
		local mark = rowMarks[b]
		if not mark then
			mark = b.face:CreateTexture(nil, "OVERLAY")
			mark:SetTexture(MARK)
			mark:SetSize(12, 12)
			mark:SetPoint("TOPRIGHT", -6, -6)
			rowMarks[b] = mark
		end
		mark:SetShown(r.mark and true or false)
		if r0 and r.key == r0.key then chosenRow = b end
	end
	content:SetHeight(math.max(1, -rows:Lay(#shownRows, 0, 2)))
	-- the details again only when what they show changed: another entry, its records, the player's place
	local again = not found or not r0 or found.key ~= r0.key or (r0.e and changed[keyOf(r0.e)]) or drawnAt == nil
		or drawnMap ~= map or drawnX ~= select(2, player())
	if again then
		local keep = found and r0 and found.key == r0.key and detailStart or 1
		drawChosen(r0)
		if keep > 1 and r0 and r0.e then
			detailStart = keep
			redrawDetails()
		end
	elseif found then
		found = r0
		drawMap(found)
	end
	changed = {}
	drawnAt, drawnMap = version, map
	drawnX, drawnY = select(2, player())
	if taken then WC.Window.AimPage() end
end
draw = WC.Perf.Wrap("Compendium list", draw)

-- on the cursor only the lit row, the details and the map's lit pin change
local function hover(r, b)
	if chosen == r.key and found and found.key == r.key then return end
	if chosenRow and chosenRow ~= b then chosenRow:SetChosen(false) end
	chosen, chosenRow = r.key, b
	b:SetChosen(true)
	drawChosen(r)
end
-- a press: a zone's heading opens or closes; with the controller, an entry's details take the cursor
local function press(r, b)
	if r.zone then
		opened[r.zone] = not opened[r.zone] or nil
		chosen = r.key
		draw()
		return
	end
	if WC.Mouse() then return end
	hover(r, b)
	local first = detailRows and detailRows[detailStart]
	if first then WC.AimCursor(window(), first.stop) end
end

local function setView(i)
	kind = (i - 1) % #B.KINDS + 1
	chosen, found = nil, nil
	draw()
	if page:IsVisible() then WC.Window.AimPage() end
end

-- the nearest spot of the chosen thing on map, as the aim's points (0-100); nil with none
local function spotsOf(r)
	local placed = r and r.e and r.map and (r.placed or placeOf(r.e, r.map))
	local m = r and r.map and C.Map(r.map)
	if not (placed and m and #placed.spots > 0) then return nil end
	local pmap, px, py = player()
	local pts = {}
	for _, p in ipairs(placed.spots) do
		pts[#pts + 1] = { map = r.map, x = p.x / m.w * 100, y = p.y / m.h * 100,
			d = (pmap == r.map and px) and (p.x - px) ^ 2 + (p.y - py) ^ 2 or 0 }
	end
	table.sort(pts, function(a, b) return a.d < b.d end)
	return pts
end

local function build(p)
	page = p
	local names = {}
	for i, k in ipairs(B.KINDS) do names[i] = k.name end
	views = WC.Window.Views(p, names, setView)
	local parts = S.ListPage(views.body, LIST, HEAD, function() draw() end)
	list, content, detail = parts.list, parts.content, parts.detail
	ledger = S.Ledger(detail)
	rows = S.List(content, hover, press)
	-- the details scroll with the mouse's wheel
	detail:EnableMouseWheel(true)
	detail:SetScript("OnMouseWheel", function(_, delta)
		if not (found and found.e) then return end
		local was = detailStart
		detailStart = math.max(1, math.min(math.max(1, detailTotal - 2), detailStart - delta * 3))
		if detailStart ~= was then redrawDetails() end
	end)
	-- the head's map, in a bark rim as Explore's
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
	mapNote = rim:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	mapNote:SetPoint("BOTTOM", 0, 6)
	WC.MarkIgnored(mini)
	mini:SetScript("OnSizeChanged", function() if found and found.e then drawMap(found) end end)
end

-- the game sent a name the page was waiting for: the page again, soon
local waiting
local function soon()
	if waiting or not (page and page:IsVisible()) then return end
	waiting = true
	C_Timer.After(0.2, function()
		waiting = false
		if found and found.e then changed[keyOf(found.e)] = true end
		draw()
	end)
end
local names = CreateFrame("Frame")
names:RegisterEvent("ITEM_DATA_LOAD_RESULT")
names:RegisterEvent("QUEST_DATA_LOAD_RESULT")
names:RegisterEvent("QUEST_LOG_UPDATE")
names:SetScript("OnEvent", soon)
WC.Aim.OnChange(function() if page and page:IsVisible() then WC.Window.AimPage() end end)

WC.Companion.AddTab("Compendium", function(p)
	build(p) -- while hidden, where making frames costs the cursor nothing
	p.pad = {
		step = function(dir) setView(kind + dir) end,
		spot = detail,
		spotCentre = true, -- the button centred on the foot plate
		square = function()
			local r = found
			if not (r and r.e) then return end
			if WC.Aim.Holds("compendium", r.e and keyOf(r.e)) then
				WC.Aim.Release("compendium")
			else
				local pts = spotsOf(r)
				if pts then WC.Aim.Set("compendium", keyOf(r.e), pts, (r.name:gsub("^%s+", ""))) end
			end
		end,
		squareLabel = function()
			local r = found
			if not (r and r.e and WC.Aim.Can()) then return nil end
			if WC.Aim.Holds("compendium", keyOf(r.e)) then return WC.Aim.Words(true) end
			return spotsOf(r) and WC.Aim.Words(false) or nil
		end,
		first = function() return chosenRow or rows.rows[1] end,
	}
	-- while shown: the arrow as the player moves and turns; the list again when what Harvest saw
	-- changed, the player's map did, the player walked MOVED yards, or the places were found
	local since = 0
	local solved = false
	p:SetScript("OnUpdate", function(_, elapsed)
		drawArrow()
		solved = solve() or solved
		since = since + elapsed
		if since < 0.5 then return end
		since = 0
		local map, x, y = player()
		local walked = x and drawnX and math.sqrt((x - drawnX) ^ 2 + (y - drawnY) ^ 2) >= MOVED
		if drawnAt ~= version or map ~= drawnMap or walked or solved then
			solved = false
			draw()
		end
	end)
	p:HookScript("OnShow", function()
		C.Read()
		-- a fresh look: the order taken again, the nearest first
		order, chosen, found = nil, nil, nil
		draw()
	end)
end)
