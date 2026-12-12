-- Compendium view-model builders (M): vendor, item, quest, NPC, object, zone, haul,
-- and Home/Nearby/To-do/Market list rows. Loaded unconditionally for Provide.lua.
local C = HarvestChecklist
local bs = C.BookState
local Src, B, T, R = C.Sources, C.Book, C.Places, C.Game
local S = WC.Style
local FX, P, L, MK, UI, nav = bs.FX, bs.P, bs.L, bs.MK, bs.UI, bs.nav
local ART, SERVICE = bs.ART, bs.SERVICE
local keyOf, placeOf, spent = bs.keyOf, bs.placeOf, bs.spent
local itemName, questTitle, me, questsOf, best = bs.itemName, bs.questTitle, bs.me, bs.questsOf, bs.best
local nameOf, zoneName, isWide, lastMap, player = bs.nameOf, bs.zoneName, bs.isWide, bs.lastMap, bs.player
local yards, day, money, pct, join, plural = bs.yards, bs.day, bs.money, bs.pct, bs.join, bs.plural
local levels, whereWords, wares, titleOf, gapsOf = bs.levels, bs.whereWords, bs.wares, bs.titleOf, bs.gapsOf
local questState, questCounts, quests, todosOf = bs.questState, bs.questCounts, bs.quests, bs.todosOf
local ICONS, QUEST_WORDS, QUEST_ORDER = bs.ICONS, bs.QUEST_WORDS, bs.QUEST_ORDER
local askedItems = bs.askedItems

local SHOW = 5          -- a thing's section shows this many rows, then "All n"
local NEAR = 100        -- Nearby's first heading: within this many yards

local NO_ICON, COIN_ICON = 134400, 133784
local NOTE_ICON = [[Interface\Icons\INV_Misc_Note_01]]
-- a trainer's kind (Book's fact trainerType: C_Trainer.GetTrainerType, Enum.TrainerType)
local TRAINER = bs.TRAINER

local ATLAS = { vendor = "crosshair_buy_32", trainer = "crosshair_trainer_32", giver = S.QUEST.offered,
	service = "chatballon", creature = "vignettekill", object = "vignetteloot" }
local NODES = { [182] = "professions_tracking_herb", [186] = "professions_tracking_ore" }
local NODE_WORDS, CLASS = bs.NODE_WORDS, bs.CLASS

-- the game's interaction windows by the name Harvest writes (Units.lua), in words


local function costsOf(v)
	local out = {}
	if type(v) == "table" then
		for id, n in pairs(v) do out[#out + 1] = { id, n } end
	elseif type(v) == "string" then
		for id, n in v:gmatch("(%d+)%*(%d+)") do out[#out + 1] = { tonumber(id), tonumber(n) } end
	end
	table.sort(out, function(a, b) return a[1] < b[1] end)
	return out
end
local function price(w)
	local parts = {}
	if (w.price or 0) > 0 then parts[1] = money(w.price) end
	for _, c in ipairs(costsOf(w.currencies)) do
		parts[#parts + 1] = ("%d |T%s:0|t"):format(c[2], R.CurrencyIcon(c[1]) or NO_ICON)
	end
	for _, c in ipairs(costsOf(w.items)) do
		parts[#parts + 1] = ("%d |T%s:0|t"):format(c[2], R.ItemIcon(c[1]) or NO_ICON)
	end
	local s = table.concat(parts, " ")
	-- a ware sold several at once: its price is for the stack ("10c for 5")
	if s ~= "" and (w.stack or 1) > 1 then s = s .. (" for %d"):format(w.stack) end
	return s
end

-- Places' models: what each place holds, as items. A row: { key (its identity: the cursor is kept
-- on it by this), name, right (its words at the right: a distance, a price), icon (a file or
-- texture ID) or atlas, colour (the name's), go (the place cross pushes) or act (cross's one
-- action, actWords its words), e (an entry: the preview shows it), map, placed, pending, link (an
-- item, spell or quest: its tooltip), mark (a visit would read more of it: the game's unread dot),
-- dim }. A heading: { heading = words, right = words }. A note: { note = words } (no stop: what is
-- still arriving). M.of(entry) -> { items, chips (a List's filter: { { key, name } }), chip (the
-- one on), waiting (nothing to show yet: the bar alone), count }.

local M = bs.M
M.askedItems = bs.askedItems

-- Explicit row kind (docs/ui-style.md §3): "field", "command", "thing", "door", or "fact".
-- Declared on rows/sections or read strictly from action fields, never inferred from wording.
function M.rowKind(it)
	if not it then return "fact" end
	if it.kind then return it.kind end
	if it.box then return "field" end
	if it.secure or it.act then return "command" end
	if it.go then return it.go.record and "thing" or "door" end
	return "fact"
end

-- this character's standing with creature npc: its reaction to them as their newest record of it read
-- it (Book's B.ReactionOf); nil when none of theirs did (never another's, nor other players')
-- whether the book's things are all known: the journal read and other players' records applied (a list,
-- a count or a section of the book's says nothing it would take back before then)
function M.known() return C.Ready() and FX.claimsDone end
-- a boss encounter's name: the packs', else the client's (Encounters.lua), else its bosses' (round
-- R1's compare said "Encounter 236"), else its ID; every page that names one asks here
function M.encounterName(id)
	local enc = C.Claims.Encounter(id)
	local name = enc and enc.name or C.Encounters[id]
	if name then return name end
	local said = {}
	for _, npc in ipairs(enc and enc.bosses or {}) do said[#said + 1] = C.NpcLabel(npc) end
	return #said > 0 and table.concat(said, ", ") or ("Encounter " .. id)
end
function M.standingWith(npc)
	local e = npc and bs.book.npcs[npc]
	return e and B.ReactionOf(e, me()) or nil
end
-- what others' ware w costs: its coin at each standing (M.prices) and what it costs besides coin, each
-- by its count and its name ("2 Alterac Valley Mark of Honor": the game's, else the packs'), never a
-- bare icon or number ("unnamed" while no source names it)
function M.wareCost(w, own, one)
	local parts = { (one and M.priceAt or M.prices)(w.cost, own, w.stack) }
	for _, c in ipairs(w.costs or {}) do
		local name = c.item and (R.ItemName(c.item) or C.Claims.ItemName(c.item))
			or c.currency and R.CurrencyName(c.currency)
		parts[#parts + 1] = ("%d %s"):format(c.n, name or "unnamed")
	end
	return join(parts, "  ")
end
-- a limited ware: the most any of them read in stock ("limited, at most 5": stockMax over every read,
-- never the stock at one moment)
function M.wareStock(w)
	if not w.limited then return nil end
	return w.stockMax and ("limited, at most %d"):format(w.stockMax) or "limited"
end
-- one price of a ware, lesson or flight (cost as M.prices'), for a row with a name beside it: the price
-- at this character's standing, else, their standing not known or unpriced, the lowest to the highest
-- recorded ("25c to 30c for 5"); nil when none was recorded
function M.priceAt(cost, own, stack)
	if own and (cost[own] or 0) > 0 then return M.forStack(cost[own], stack) end
	local lo, hi
	for st = 4, 8 do
		local c = cost[st] or 0
		if c > 0 then lo, hi = math.min(lo or c, c), math.max(hi or c, c) end
	end
	if not lo then return nil end
	return lo == hi and M.forStack(lo, stack) or (money(lo) .. " to " .. M.forStack(hi, stack))
end
-- copper as a price of stack (a ware sold several at once: "10c for 5")
function M.forStack(copper, stack)
	return money(copper) .. ((stack or 1) > 1 and (" for %d"):format(stack) or "")
end
-- what a ware, lesson or flight costs at each standing other players recorded (cost: { [standing
-- 4..8] = copper }, each for stack): the price at this character's own standing first, plain, then
-- every other one by its standing's name ("27c  Neutral 30c  Honored 25c"); with no price at their
-- standing, or their standing not known, each by its name. nil when none was recorded above nothing
function M.prices(cost, own, stack)
	local parts = {}
	if own and (cost[own] or 0) > 0 then parts[1] = M.forStack(cost[own], stack) end
	for st = 4, 8 do
		if st ~= own and (cost[st] or 0) > 0 then
			parts[#parts + 1] = (R.StandingName(st) or ("Standing %d"):format(st)) .. " " .. M.forStack(cost[st], stack)
		end
	end
	return #parts > 0 and table.concat(parts, "  ") or nil
end

-- an entry's own icon, on a row and a pin alike: a node by its kind, a vendor that repairs (our read, else
-- others' when ours never said) the game's repair cursor, else its kind's
local REPAIR_ATLAS = "crosshair_repairnpc_32"
local function entryAtlas(e)
	if e.gather and NODES[e.gather] then return NODES[e.gather] end
	local kind = B.Word(e)
	local repairs = B.Fact(e, "repair")
	if repairs == nil then repairs = B.Claimed(e, "repair") end
	if kind == "vendor" and repairs then return REPAIR_ATLAS end
	return ATLAS[kind]
end
-- a row's icon: the game's "?" or "!" for a giver with a quest to hand in or to take, else its own
local function rowIcon(e, item)
	if item.ready then return ART.ready end
	if item.offered then return ART.quest end
	return entryAtlas(e)
end

-- what a thing's row says wherever the player stands: its name, icon and marks (made ahead, a slice
-- at a time, for a search's hits: FX.searchWork, with the zone it was last seen in, `at`)
function M.thingBase(e)
	local base = { name = nameOf(e), mark = #gapsOf(e) > 0, unseen = e.unseen }
	if B.QuestsAt(e) then
		local q = questCounts(e)
		base.offered, base.ready = q.offered > 0, q.ready > 0
	end
	base.atlas, base.icon = rowIcon(e, base)
	return base
end
-- An encounter's pull spots: where other players' records say it was pulled (EG Link's positions:
-- the instance and its world yards, with the client's zone map where one holds the ground), each
-- { pulled, instance, zone }. No yards: whether those x and y are UnitPosition's in the same order is
-- unproven, so a distance from them would be a guess.
function M.pullSpots(enc)
	local inst = enc.map and C.Claims.Instance(enc.map)
	local out = {}
	for _, p in ipairs(enc.positions or {}) do
		out[#out + 1] = { pulled = true, instance = p.map,
			zone = (p.uiMap and p.uiMap > 0 and zoneName(p.uiMap)) or (inst and inst.name) or nil }
	end
	return out
end
-- a boss's places in others' records: the pull spots of the encounters it is a boss of
function M.bossSpots(npc)
	local out = {}
	for _, eid in ipairs(npc and C.Claims.BossEncounters(npc) or {}) do
		local enc = C.Claims.Encounter(eid)
		for _, sp in ipairs(enc and M.pullSpots(enc) or {}) do out[#out + 1] = sp end
	end
	return out
end
-- A place's words, the one way every page, row and panel says it: spots (nearest first, each with
-- a zone) as the zone of the first; pull spots counted ("1 spot in Blackrock Depths"); nil none.
function M.placeWords(spots)
	local s = spots and spots[1]
	if not (s and s.zone) then return nil end
	if not s.pulled then return s.zone end
	local n = 0
	for _, o in ipairs(spots) do if o.pulled and o.zone == s.zone then n = n + 1 end end
	return ("%s in %s"):format(plural(n, "spot", "spots"), s.zone)
end
-- the zone a thing was last seen in, and its words: else where others' records put it (a boss's
-- encounters' pull spots), else "no place"
function M.lastSeen(e)
	local at = lastMap(e)
	if at then return at, zoneName(at) end
	return nil, M.placeWords(e.npc and M.bossSpots(e.npc)) or "no place"
end
-- a thing seen on map as a row (here: on the player's map, its place asked and the distance said);
-- base: its M.thingBase when made ahead
function M.thingRow(e, map, here, px, py, keySuffix, base)
	base = base or M.thingBase(e)
	local item = { key = keyOf(e) .. (keySuffix or ""), e = e, name = base.name, go = P.thing(keyOf(e)), map = map,
		mark = base.mark, unseen = base.unseen, offered = base.offered, ready = base.ready, atlas = base.atlas, icon = base.icon }
	if map and e.maps[map] then
		local placed, pending = placeOf(e, map)
		item.placed, item.pending = placed, pending
		if here then
			item.dist = not pending and B.Distance(placed, px, py) or nil
			item.right = pending and "finding" or whereWords(placed, px, py)
		else
			item.right = pending and "finding" or (placed and "" or "spot ?")
		end
	elseif base.atWords then
		item.map, item.right = base.at, base.atWords
	else
		item.map, item.right = M.lastSeen(e)
	end
	return item
end

-- The held order of a list (the design, section 5: sorted when entered and when popped back to;
-- while looked at, rows never move under the cursor; a thing new to the list goes after those
-- held; put right once when what it waits on has arrived, the cursor staying on its thing): ent's
-- order, taken anew when it has none, when it was popped back to (ent.reorder), or when it was taken
-- before everything arrived and now it has (settled). groupOf(item) -> the item's heading's key,
-- fixed when the order is taken. Returns the items in order, each under its group.
function M.order(ent, items, before, groupOf, settled)
	local o = ent and ent.order
	if not o or ent.reorder or (not o.settled and settled) or o.sig ~= ent.filter then
		table.sort(items, before)
		o = { group = {}, rank = {}, n = #items, held = #items, settled = settled }
		for i, it in ipairs(items) do
			o.rank[it.key], o.group[it.key] = i, groupOf(it)
		end
		if not ent then return o end
		o.sig = ent.filter
		ent.order, ent.reorder = o, nil
		ent.taken = true -- the cursor goes to the thing it was on (or the first)
	else
		local fresh = {}
		for _, it in ipairs(items) do
			if not o.rank[it.key] then fresh[#fresh + 1] = it end
		end
		table.sort(fresh, before)
		for _, it in ipairs(fresh) do
			o.n = o.n + 1
			o.rank[it.key] = o.n
			o.group[it.key] = groupOf(it)
		end
		table.sort(items, function(a, b) return o.rank[a.key] < o.rank[b.key] end)
	end
	return o
end
local function byDistance(a, b)
	if (a.dist ~= nil) ~= (b.dist ~= nil) then return a.dist ~= nil end
	if a.dist and a.dist ~= b.dist then return a.dist < b.dist end
	if a.name ~= b.name then return a.name < b.name end
	return a.key < b.key
end
local function byName(a, b)
	if a.name ~= b.name then return a.name < b.name end
	return a.key < b.key
end
M.byDistance, M.byName = byDistance, byName

-- items under their headings: groups { { key, name } } in order (a group none holds: no heading;
-- a group's name nil: its rows with no heading)
function M.grouped(items, o, groups)
	local out = {}
	for _, g in ipairs(groups) do
		local start = #out
		for _, it in ipairs(items) do
			if o.group[it.key] == g.key then
				if #out == start and g.name then out[#out + 1] = { heading = g.name, key = "head:" .. g.key } end
				out[#out + 1] = it
			end
		end
		if g.name and #out > start then out[start + 1].right = tostring(#out - start - 1) end
	end
	return out
end


-- A list of the things of one map: the player's (Nearby: nearest first, under "Within 100 yd",
-- "Farther", "Spot not known") or another's (by name, a heading a part of the zone the game names
-- at each thing's place, "Not placed" last); filter: a kind (Book's B.KINDS) or "all"
local function onMap(ent, map, filter, isZone)
	local pmap, px, py = player()
	local here = map ~= nil and map == pmap
	local items = {}
	for _, e in ipairs(FX.byMap[map] or {}) do
		if e.maps[map] and B.Holds(e, filter) then items[#items + 1] = M.thingRow(e, map, here, px, py) end
	end
	local claimsPending = not FX.claimsDone
	local pending = not C.Ready() or (not isZone and claimsPending)
	-- The zone holds its complete list, including the sections following these map rows.
	if isZone then ent = nil end
	for _, it in ipairs(items) do pending = pending or it.pending end
	-- none: said, never a blank well (Nearby in a battleground was an empty page)
	if #items == 0 and not pending and not (isZone and claimsPending) then
		return { { note = "None seen", key = "note" } }, false, false
	end
	if here then
		local o = M.order(ent, items, byDistance, function(it)
			if it.dist == nil then return "none" end
			return it.dist <= NEAR and "near" or "far"
		end, not pending)
		return M.grouped(items, o, { { key = "near", name = ("Within %d yd"):format(NEAR) }, { key = "far", name = "Farther" },
			{ key = "none", name = "Spot not known" } }), pending, isZone and claimsPending or false
	end
	-- another map: a part of it the game names at the thing's place, else the zone's own
	local o = M.order(ent, items, byName, function(it)
		local p = B.Middle(it.placed)
		local m = C.Map(map)
		if not (p and m) then return "none" end
		local at = R.MapAt(map, p.x / m.w, p.y / m.h)
		return at and at.mapID ~= map and at.name or zoneName(map)
	end, not pending)
	local seen, groups = {}, {}
	for _, it in ipairs(items) do
		local g = o.group[it.key]
		if g ~= "none" and not seen[g] then
			seen[g] = true
			groups[#groups + 1] = { key = g, name = g }
		end
	end
	groups[#groups + 1] = { key = "none", name = "Not placed" }
	return M.grouped(items, o, groups), pending, isZone and claimsPending or false
end

-- The Haul (the window design, 2.5): what play gave, this session or all time (Loot's tallies,
-- WC.LootData.Haul), a run a way it came (kills, gathering, fishing, containers), an item a row,
-- what each line was worth first; the trail's right the whole's worth, a row's facts its share and
-- the hour's rate. A zone's page ends with what kills and fishing gave there (D.HaulHere).
local HAUL_CHIPS = { { key = "all", name = "This session" }, { key = "ever", name = "All time" } }
local RUN_NAME = { kill = "From kills", gather = "Gathered", fish = "Fished", open = "Opened" }
local RUN_COUNT = { kill = { "corpse", "corpses" }, gather = { "node", "nodes" }, fish = { "catch", "catches" }, open = { "container", "containers" } }
local function haulRows(t, scope, hours)
	local D = Src.Loot()
	local rows, worth = {}, (t.c or 0)
	local ids = {}
	for id, r in pairs(t.i) do ids[#ids + 1] = { id = id, q = r.q, worth = r.q * D.Price(id) } end
	table.sort(ids, function(a, b)
		if a.worth ~= b.worth then return a.worth > b.worth end
		return a.id < b.id
	end)
	for _, x in ipairs(ids) do
		worth = worth + x.worth
		rows[#rows + 1] = M.itemRow(x.id, join({ ("x%d"):format(x.q), x.worth > 0 and money(x.worth) or nil }, "  "), { whyLines = {
			("%d %s"):format(x.q, scope == "session" and "this session" or "in all"),
			D.Price(x.id) > 0 and ("Each %s now"):format(money(D.Price(x.id))) or "No price known",
			hours and x.worth > 0 and ("%s an hour"):format(money(x.worth / hours)) or nil } })
	end
	if (t.c or 0) > 0 then table.insert(rows, 1, { key = "coin", name = "Coin", icon = COIN_ICON, right = money(t.c) }) end
	return rows, worth
end
local function haulList(ent)
	local D = Src.Loot()
	if not (D and D.Haul) then return { { note = "Tallies not loaded", key = "note" } }, false, "" end
	local scope = (ent.filter or "all") == "all" and "session" or "all"
	local h = D.Haul(scope)
	local hours = scope == "session" and h.at and math.max(1 / 60, (time() - h.at) / 3600) or nil
	local out, total = {}, 0
	for _, r in ipairs(h.runs) do
		local rows, worth = haulRows(r, scope, hours)
		if #rows > 0 then
			total = total + worth
			local n = RUN_COUNT[r.key]
			out[#out + 1] = { heading = RUN_NAME[r.key], right = plural(r.n, n[1], n[2]), key = "head:" .. r.key }
			for _, row in ipairs(rows) do
				row.key = r.key .. ":" .. row.key
				out[#out + 1] = row
			end
		end
	end
	if #out == 0 then out[1] = { note = scope == "session" and "Nothing yet this session." or "Nothing on record yet.", key = "note" } end
	return out, false, money(total)
end
M.haulList = haulList
-- what kills and fishing gave on map: { heading, rows } or nil with nothing
local function haulHere(map)
	local D = Src.Loot()
	local t = D and D.HaulHere and D.HaulHere(map)
	if not t or not next(t.i) then return nil end
	local rows, worth = haulRows(t, "all", nil)
	return { heading = "Your haul here", right = money(worth), key = "head:haul" }, rows
end
local function haulHereList(ent)
	local head, rows = haulHere(ent.place.arg)
	if not head then return { { note = "Gone", key = "note" } }, false end
	local out = { head }
	for _, r in ipairs(rows) do out[#out + 1] = r end
	return out, false
end


-- the chips of Nearby and a zone (B.KINDS), To do's (B.TODO)
local KIND_CHIPS = { { key = "all", name = "All" } }
for _, k in ipairs(B.KINDS) do KIND_CHIPS[#KIND_CHIPS + 1] = { key = k.key, name = k.name } end
local TODO_CHIPS = { { key = "all", name = "All" } }
for _, t in ipairs(B.TODO) do TODO_CHIPS[#TODO_CHIPS + 1] = { key = t.key, name = t.name } end

-- To do: every item a visit, a kill or a walk would answer on the player's map, a row a thing and
-- section, under its section's heading, nearest first in each
local function todoList(ent)
	local pmap, px, py = player()
	local filter = ent.filter or "all"
	local items = {}
	for _, e in ipairs(pmap and FX.byMap[pmap] or {}) do
		if e.maps[pmap] and B.Holds(e, "all") then
			local tb = M.thingBase(e)
			local base = M.thingRow(e, pmap, true, px, py, nil, tb)
			local by, secs = {}, {}
			for _, td in ipairs(todosOf(e, base.placed)) do
				if not by[td.key] then
					by[td.key] = { td }
					secs[#secs + 1] = td.key
				else
					table.insert(by[td.key], td)
				end
			end
			-- a thing only seen during a holiday not on now: its items say so (and the guide waits)
			local when, on = FX.during(e)
			for _, sec in ipairs(secs) do
				if filter == "all" or filter == sec then
					local it = M.thingRow(e, pmap, true, px, py, ":" .. sec, tb)
					it.todo, it.todoWords = sec, by[sec]
					if when and not on then
						it.right = "only during " .. when
						it.away = true
					end
					items[#items + 1] = it
				end
			end
		end
	end
	local pending = not M.known()
	for _, it in ipairs(items) do pending = pending or it.pending end
	local o = M.order(ent, items, byDistance, function(it) return it.todo end, not pending)
	local groups = {}
	for _, t in ipairs(B.TODO) do groups[#groups + 1] = { key = t.key, name = filter == "all" and t.name or nil } end
	return M.grouped(items, o, groups), pending
end

-- the continent a map is on (the first map up its parents that is one), for the Zones list's headings
local function continentOf(map)
	for _ = 1, 8 do
		local info = R.MapInfo(map)
		if not info then return nil end
		if info.mapType == Enum.UIMapType.Continent then return info.mapID, info.name end
		if not info.parentMapID or info.parentMapID == 0 then return nil end
		map = info.parentMapID
	end
end

-- Zones: a row a zone a thing was seen in (a continent only for a thing seen on nothing narrower),
-- under its continent's heading, the player's zone first; what the journal holds with no map on
-- record last, under "Not recorded". The counts are FX's, kept as records come (FX.zoneCounts); none
-- shown until they have caught up after a reload (the page's status says what it waits on)
local function zonesList(ent)
	if not (M.known() and FX.zonesCaught) then return {}, true end
	local pmap = player()
	local counts = FX.zoneCounts()
	local none = counts.none
	local items = {}
	for map, n in pairs(counts.n) do
		local cid, cname = continentOf(map)
		items[#items + 1] = { key = "zone:" .. map, zone = map, name = zoneName(map), right = tostring(n), go = P.list("zone", map, zoneName(map)),
			map = map, mark = counts.marks[map] > 0, continent = cname or "Elsewhere", cid = cid or 0, n = n, here = map == pmap, atlas = "poi-town" }
	end
	if none > 0 then
		items[#items + 1] = { key = "zone:none", none = true, name = "Place not recorded", right = tostring(none), go = P.list("zone", "none", "Place not recorded"),
			continent = "Not recorded", cid = -1, n = none }
	end
	local o = M.order(ent, items, function(a, b)
		if a.here ~= b.here then return a.here == true end
		if a.cid ~= b.cid then return a.cid > b.cid end
		return byName(a, b)
	end, function(it) return it.here and "here" or it.continent end, true)
	local groups, seen = { { key = "here", name = "You are here" } }, {}
	for _, it in ipairs(items) do
		local g = o.group[it.key]
		if g ~= "here" and not seen[g] then
			seen[g] = true
			groups[#groups + 1] = { key = g, name = g }
		end
	end
	return M.grouped(items, o, groups), false
end

-- e's row in need p's list, nil when it neither answers nor is unchecked: an unchecked one's row
-- leads with what would check it ("open its shop", its lead: kept before the distance as the
-- player walks) and its preview says what that would tell
function M.pickRow(e, p, pmap, px, py)
	local a = FX.answers(e, p)
	if a == "no" then return nil end
	local here = pmap and e.maps[pmap]
	local it = M.thingRow(e, here and pmap or nil, here and true or false, px, py)
	it.elsewhere = not here
	if a == "unchecked" then
		local f = B.FACTS[p.fact]
		it.unchecked, it.lead = true, f.check:lower()
		it.right = M.led(it, it.right)
		it.why = ("? %s"):format(f.check)
	end
	return it
end
-- a row's words with its lead (M.pickRow's) before them
function M.led(it, words)
	if not it.lead then return words end
	if it.tile then return it.lead .. " " .. words end
	return (words and words ~= "") and (it.lead .. ", " .. words) or it.lead
end

-- A need's answers (FX.PICKS): here nearest first, then in other zones by zone and name; then, for
-- a need on a fact older records lack, the things of its kind no record has checked, nearest
-- first, each saying what would check it (never an empty list while some could answer)
local PICK_GROUPS = { { key = "here", name = "Here" }, { key = "away", name = "In other zones" },
	{ key = "unchecked", name = "Not checked yet" }, { key = "uncheckedAway", name = "Not checked yet, in other zones" } }
local function pickGroup(it)
	if it.unchecked then return it.elsewhere and "uncheckedAway" or "unchecked" end
	return it.elsewhere and "away" or "here"
end
local PICK_RANK = { here = 1, away = 2, unchecked = 3, uncheckedAway = 4 }
local function pickList(ent, p)
	local pmap, px, py = player()
	local items = {}
	for _, t in ipairs({ bs.book.npcs, bs.book.objects }) do
		for _, e in pairs(t) do
			items[#items + 1] = M.pickRow(e, p, pmap, px, py)
		end
	end
	local pending = not M.known()
	for _, it in ipairs(items) do pending = pending or (not it.elsewhere and it.pending) end
	local o = M.order(ent, items, function(a, b)
		local ga, gb = PICK_RANK[pickGroup(a)], PICK_RANK[pickGroup(b)]
		if ga ~= gb then return ga < gb end
		if a.elsewhere and a.right ~= b.right then return a.right < b.right end
		return byDistance(a, b)
	end, pickGroup, not pending)
	return M.grouped(items, o, PICK_GROUPS), pending
end

-- A trainer's kind (C_Trainer.GetTrainerType: 2 a profession trainer's): ours as a record said it,
-- else others'; nil when neither says
function FX.trainerKind(e)
	local k = B.Fact(e, "trainerType")
	if k == nil then k = B.Claimed(e, "trainerType") end
	return k
end
-- The professions a profession trainer teaches, by skill line: { [line] = "ours" | "theirs" }, ours
-- the lines of its lessons' spells (ProfessionSpells.lua: each profession spell's line, from the
-- client's SkillLineAbility; an ID, never a name, so every trainer ever read says it), theirs the skill
-- line other players' lessons of it need (Claims' Trainer, the pack's lines). Only a trainer whose kind
-- is a profession trainer's teaches professions: a class trainer's Poisons or Cooking lessons are none
-- the profession lines a trainer's lessons (ours) are spells of, whatever its kind
function FX.lessonLines(e)
	local out, spells = {}, C.ProfessionSpells or {}
	for _, w in ipairs(e.trainer and e.trainer.rows or {}) do
		local line = w.spell and spells[w.spell]
		if line then out[line] = "ours" end
	end
	return out
end
function FX.professionsOf(e)
	if FX.trainerKind(e) ~= TRAINER.profession then return {} end
	local out = FX.lessonLines(e)
	local t = e.npc and C.Claims.Trainer(e.npc)
	for _, w in ipairs(t and t.rows or {}) do
		if w.skill and not out[w.skill] then out[w.skill] = "theirs" end
	end
	return out
end
-- Home's Profession trainers, a level (the player, 2026-12-05: a trainer of fishing was found by
-- nothing): each profession some profession trainer teaches, by the game's name of its line (read
-- now: a line the game does not name has no row), a door to its trainers; then the trainers whose
-- kind no record said, profession trainers whose lessons none of us read, and trainers of another kind
-- one of whose lessons is a profession's spell (a kind misread never hides a real trainer: Slagg,
-- kind 0, teaching Cooking), nearest first, each saying what would tell
function M.professionLevel(ent)
	local pmap, px, py = player()
	local count, unchecked = {}, {}
	for _, e in pairs(bs.book.npcs) do
		if B.Holds(e, "trainer") then
			local kind, any = FX.trainerKind(e), false
			for line in pairs(FX.professionsOf(e)) do
				count[line], any = (count[line] or 0) + 1, true
			end
			if not any and (kind == nil or kind == TRAINER.profession or next(FX.lessonLines(e))) then
				local here = pmap and e.maps[pmap]
				local it = M.thingRow(e, here and pmap or nil, here and true or false, px, py)
				it.elsewhere, it.unchecked, it.lead = not here, true, "open its lessons"
				it.right = M.led(it, it.right)
				unchecked[#unchecked + 1] = it
			end
		end
	end
	local out = {}
	for line, n in pairs(count) do
		local name = R.SkillLineName(line)
		if name then
			out[#out + 1] = { key = "prof:" .. line, name = name, right = plural(n, "trainer", "trainers"), atlas = "Profession",
				go = P.list("profession", line, ("%s trainers"):format(name)) }
		end
	end
	table.sort(out, function(x, y) return x.name < y.name or (x.name == y.name and x.key < y.key) end)
	if #unchecked > 0 then
		local o = M.order(ent, unchecked, byDistance, function(it) return it.elsewhere and "uncheckedAway" or "unchecked" end, M.known())
		for _, it in ipairs(M.grouped(unchecked, o, PICK_GROUPS)) do out[#out + 1] = it end
	end
	return out, not M.known()
end
-- A profession's trainers (its skill line's; theirs saying so): here nearest first, then by zone
function M.professionTrainers(ent, line)
	local pmap, px, py = player()
	local items = {}
	for _, e in pairs(bs.book.npcs) do
		local whose = FX.professionsOf(e)[line]
		if whose then
			local here = pmap and e.maps[pmap]
			local it = M.thingRow(e, here and pmap or nil, here and true or false, px, py)
			it.elsewhere = not here
			if whose == "theirs" and not e.unseen then it.right = join({ it.right, "others" }, ", ") end
			items[#items + 1] = it
		end
	end
	local o = M.order(ent, items, function(x, y)
		if x.elsewhere ~= y.elsewhere then return not x.elsewhere end
		if x.elsewhere and x.right ~= y.right then return x.right < y.right end
		return byDistance(x, y)
	end, function(it) return it.elsewhere and "away" or "here" end, M.known())
	return M.grouped(items, o, PICK_GROUPS), not M.known()
end


-- every need's answers in one pass over the book, kept for one draw or patch (each clears it) at
-- the player's place: Home asks each need's tile, Find each need's row, and each asked alone walked
-- every entry (ten needs, ten passes, a list per entry per pass: Home's model took 7.5 ms on average
-- in the game, 2026-12-04)
function M.nearestAll()
	local pmap, px, py = player()
	local memo = FX.nearestMemo
	if memo and memo.map == pmap and memo.x == px and memo.y == py then return memo.by end
	local by = {}
	for _, p in ipairs(FX.PICKS) do by[p.key] = { here = 0, all = 0, unchecked = 0 } end
	FX.nearestMemo = { map = pmap, x = px, y = py, by = by }
	-- (the entries with answers, in the order filed: FX.ans keyed by entries walks in their addresses'
	-- order, and the places asked here are solved in the order asked)
	local function tally(e, membership)
		local here = pmap and e.maps[pmap]
		local placed, d, solved, finding
		for key, a in pairs(membership or FX.answersOf(e)) do
			local r = by[key]
			if a == "yes" then r.all = r.all + 1 else r.unchecked = r.unchecked + 1 end
			if here then
				if a == "yes" then r.here = r.here + 1 end
				if not solved then
					solved = true
					placed, finding = placeOf(e, pmap)
					d = B.Distance(placed, px, py)
				end
				-- an answer here whose place is still being found: the nearest not known yet
				if finding then r.finding = true end
				local was = a == "yes" and r.best or r.near
				if d and (not was or d < was.dist) then
					local it = { e = e, dist = d, placed = placed, map = pmap }
					if a == "yes" then r.best = it else r.near = it end
				end
			end
		end
	end
	for _, e in ipairs(FX.filed) do
		local membership = FX.ans[e]
		if membership ~= nil then tally(e, membership) end
	end
	return by
end
-- need p here: its nearest answer { e, dist, placed, map } or nil, how many answer it here and in
-- all, its nearest unchecked thing here (the same shape) or nil, how many are unchecked in all, and
-- whether a place of one here is still being found (the nearest then not known)
function M.nearest(p)
	local r = M.nearestAll()[p.key]
	return r.best, r.here, r.all, r.near, r.unchecked, r.finding
end

-- The search's scoring, a slice a frame (FX.search's job): each key scored (Find.lua's F.Score),
-- its distance here or its zone elsewhere, kept if among the first FX.SHOWN; done, the hits shown.
-- An index still building is scored as it stands: what it adds asks the words again (FX.work's regrow).
function FX.searchWork()
	local job = FX.job
	if not job or not C.NpcIndexReady() then return false end
	local F = C.Find
	if not job.m then
		if spent() then return false end
		job.m = F.Match(FX.ix, job.text)
		return false
	end
	local pmap, px, py = player()
	local keys = job.m.keys
	while job.i <= #keys and not spent() do
		local key = keys[job.i]
		job.i = job.i + 1
		local e = FX.entryOf(key)
		local item = not e and tonumber(key:match("^item:(%d+)$"))
		local recipe = not e and tonumber(key:match("^recipe:(%d+)$"))
		if (item or recipe) and FX.ix.entries[key] then
			-- An item or recipe matched by name has no place of its own.
			local hit = F.Score(FX.ix, job.m, key)
			job.hits[key], job.n = hit, job.n + 1
			FX.keep(job.heap, { key = key, item = item, recipe = recipe, hit = hit, best = hit.best or 0, whole = hit.whole or 0, exact = hit.exact or false,
				name = FX.nameIn(key) })
		elseif e and FX.ix.entries[key] then
			local hit = F.Score(FX.ix, job.m, key)
			job.hits[key], job.n = hit, job.n + 1
			local here = pmap and e.maps[pmap]
			local placed = here and placeOf(e, pmap)
			local at = not here and lastMap(e)
			FX.keep(job.heap, { key = key, e = e, hit = hit, here = here, best = hit.best or 0, whole = hit.whole or 0,
				exact = hit.exact or false, dist = placed and B.Distance(placed, px, py) or nil,
				away = (not here) and (at and zoneName(at) or "no place") or nil, name = FX.nameIn(key) or nameOf(e) })
		end
	end
	if job.i <= #keys then return false end
	-- the hits' rows made a slice at a time, what they say wherever the player stands (M.thingBase,
	-- the reason each matched): made at the draw that showed them, 100 rows were most of a 6 ms frame
	-- (book_replay, 2026-12-05)
	local top = job.heap
	if not job.r then
		table.sort(top, F.Before)
		job.r = 1
	end
	while job.r <= #top and not spent() do
		local l = top[job.r]
		job.r = job.r + 1
		if l.e then
			l.base, l.why = M.thingBase(l.e), FX.why(l.e, l.hit)
			if not l.here then l.base.at, l.base.atWords = M.lastSeen(l.e) end
		end
	end
	if job.r <= #top then return false end
	-- the hits shown, and the page drawn for them, in a frame of their own: after a last slice of
	-- scoring the same frame ran over the room (8.7 ms at "g" on the real journal, 2026-12-05)
	if not job.scored then
		job.scored = true
		return false
	end
	FX.job, FX.query, FX.hits, FX.n, FX.top = nil, job.text, job.hits, job.n, top
	if WC.StartupMark and FX.n > 0 then
		WC.StartupMark("Search first answered", FX.n)
		if FX.built then WC.StartupMark("Search answered", FX.n) end
	end
	-- asked again for a new order: taken anew from these (the cursor kept on its thing), never
	-- by the reorder flag, which would ask again
	if job.rerank and nav:Top().place.kind == "home" then nav:Top().order = nil end
	return true
end
-- first of the readers: the words the player typed are what the page waits on most, and the places'
-- share would otherwise take the whole slice while a list's places are solved
-- (once the index is built: the search's reader says so before it)
L.reader("matches", { words = "Finding matches", pending = function(ent) return FX.job ~= nil and FX.built and ent.place.kind == "home" end,
	progress = function() return FX.job and FX.job.i - 1 or 0, FX.job and FX.job.m and #FX.job.m.keys or 0 end, work = function() return FX.searchWork() end }, 1)

-- The search's matches, under Home's search row while words are asked: what they match ranked
-- (Find.lua's exact rule and order), each row saying why at its right
local function findRows(ent, out)
	local pmap, px, py = player()
	-- (nothing answered yet: the status in the band says what it waits on)
	if FX.query == nil or FX.query == "" then return out, FX.job ~= nil end
	-- the whole index answered, or what of it is built so far (said in the band, and by the count)
	local whole = M.known() and FX.built
	-- the first FX.SHOWN hits in the search's order (FX.searchWork kept them as they were scored),
	-- each a row: a first letter matched 1,232 things on the real journal; the rest are said in a
	-- line, more letters narrowing them. The order taken anew asks the search again (FX.rerank).
	if ent.reorder and ent.order and ent.query == FX.query then FX.rerank() end
	local items = {}
	for _, l in ipairs(FX.top) do
		local it
		if l.recipe then
			it = M.recipeRow(l.recipe)
			it.why = "recipe"
		elseif l.item then
			-- the packs' name of it (the client's), the game's with its icon and its first way to get it
			-- once the row is painted (fill: never a hundred items asked of the server at once)
			it = { key = l.key, item = l.item, name = l.name or "An item", right = "", link = { item = l.item },
				go = P.thing(l.key), fill = M.itemHitFill, why = "item" }
		else
			it = M.thingRow(l.e, l.here and pmap or nil, l.here and true or false, px, py, nil, l.base)
			it.why = l.why or FX.why(l.e, l.hit)
		end
		it.best, it.whole, it.exact, it.away = l.best, l.whole, l.exact, l.away
		items[#items + 1] = it
	end
	if ent.query ~= FX.query then
		ent.query, ent.order = FX.query, nil
	end
	local o = M.order(ent, items, C.Find.Before, function() return "hits" end, whole)
	local count = plural(FX.n, "match", "matches") .. (whole and "" or " so far")
	for _, it in ipairs(M.grouped(items, o, { { key = "hits", name = count } })) do out[#out + 1] = it end
	if FX.n == 0 then out[#out + 1] = { note = whole and "0 matches" or "None so far", key = "note" } end
	if FX.n > #FX.top then out[#out + 1] = { note = ("%d more"):format(FX.n - #FX.top), key = "note:more" } end
	return out, false
end

-- A thing's page: its sections as headings over rows (the design, 9.3: what it does for you now,
-- what it gives, what it takes, what is still unknown; empty sections not drawn), a section longer
-- than SHOW its first rows and "All n", and the facts the preview says
local function itemRow(id, right, extra)
	local it = { key = "item:" .. id, name = itemName(id) or C.Claims.ItemName(id) or "An item the game has not sent yet", icon = R.ItemIcon(id) or NO_ICON,
		right = right or "", link = { item = id }, go = P.thing("item:" .. id) }
	for k, v in pairs(extra or {}) do it[k] = v end
	return it
end
M.itemRow = itemRow
-- A creature's loot (Loot's tallies, when loaded; the window design 2.4): each way it gives, a
-- section whose heading carries the count its rates are over (a rate without its count misleads at
-- small counts), a row an item and its rate; the preview's facts for a row the rate's 95% interval
-- (Wilson's), how many of how many, and what one is worth now. A group's kills apart (what a
-- group's corpse holds for us is not what a lone kill's holds), never mixed in.
local VERB = { { "^Corpses", "Drops" }, { "^Skinning", "Skinned" }, { "^Herbalism", "Herbs gathered" }, { "^Mining", "Mined" },
	{ "^Pickpocket", "Pickpocketed" }, { "^Herb Gathering", "Herbs gathered" }, { "^Opening", "Opened" } }
local function verb(label)
	for _, v in ipairs(VERB) do
		local out, n = label:gsub(v[1], v[2])
		if n > 0 then return out end
	end
	return label
end
local function interval(n, of)
	if of <= 0 then return 0, 1 end
	local z, p = 1.96, n / of
	local d = 1 + z * z / of
	local mid = (p + z * z / (2 * of)) / d
	local half = z * math.sqrt(p * (1 - p) / of + z * z / (4 * of * of)) / d
	return math.max(0, mid - half), math.min(1, mid + half)
end
M.interval = interval
local NODE_VERB = { herb = "Herbs gathered", mine = "Mined", chest = "Opened", object = "Opened" }
local function mobRows(s)
	local rows = {}
	local of = s.times or 0
	if s.coin and s.coin > 0 then rows[1] = { key = "coin", name = "Coin a kill", icon = COIN_ICON, right = money(s.coin) } end
	for _, d in ipairs(s.drops or {}) do
		local n, over = d.n, d.of or of
		local lo, hi = interval(n, over)
		rows[#rows + 1] = itemRow(d.id, pct(n / math.max(1, over)), { n = n, whyLines = {
			("%s, between %s and %s"):format(pct(n / math.max(1, over)), pct(lo), pct(hi)),
			("%d of %d"):format(n, over),
			(d.each or 0) > 0 and ("Each %s now"):format(money(d.each)) or nil } })
	end
	return rows
end
function M.mobSections(npc)
	local out = {}
	local D = Src.Loot()
	local mob = D and D.Mob and D.Mob(npc)
	for i, ms in ipairs(mob and mob.sections or {}) do
		local of = ms.times or 0
		local rows = mobRows(ms)
		if #rows > 0 then
			out[#out + 1] = { label = verb(ms.label),
				right = of > 0 and (i == 1 and ("of %d looted"):format(of) or ("of %d"):format(of)) or "", rows = rows }
		end
	end
	local group = D and D.GroupMob and D.GroupMob(npc)
	local first = group and group.sections and group.sections[1]
	if first then
		local rows = mobRows(first)
		if #rows > 0 then out[#out + 1] = { label = "In a group", right = ("of %d looted"):format(first.times or 0), rows = rows } end
	end
	return out
end
-- what a kill of npc is worth (its lone kills' tallies at today's prices): the sum, the skinning's
-- share of it, the coin, the corpses it rests on; nil with no corpse on record
function M.killWorth(npc)
	local D = Src.Loot()
	local mob = D and D.Mob and D.Mob(npc)
	local first = mob and mob.sections and mob.sections[1]
	if not first then return nil end
	local skin = 0
	for _, ms in ipairs(mob.sections) do if ms.label == "Skinning" then skin = ms.worth or 0 end end
	return mob.worth or 0, skin, first.coin or 0, first.times or 0
end
-- with n corpses looted, the rate under which a drop has a 1 in 20 chance of never having shown
local function unseenUnder(n) return 1 - 0.05 ^ (1 / n) end
M.unseenUnder = unseenUnder
M.REACTION = { "Hated", "Hostile", "Unfriendly", "Neutral", "Friendly", "Honored", "Revered", "Exalted" }

-- Facts under the map on a creature's or object's own page, as entries for Style.Summary:
-- omits what the left column already shows (level, type, class, zone) and omits third-party
-- spot counts when the player already placed the thing (provenance lives behind How we know).
-- Importance roles ("lead", "secondary", "detail") are declared explicitly from domain structure
-- (never inferred from wording):
--   - Farmed hostile (non-rare combat creature with kill worth): Kill worth leads (with skinning/
--     coin as its subordinate breakdown); distance is secondary; kills and reaction are details.
--   - Rare (rare / rareelite, observed or claimed): distance leads (finding it comes first);
--     kill worth (when known) is secondary; kills, reaction, caveats, and heat are details.
--   - Utility NPC (vendor, trainer, quest giver, service): distance leads; hostile/unfriendly
--     reaction or seasonal holiday elevates to secondary; friendly reaction and caveats are details.
--   - Object: distance leads; opened count and caveats follow as details.
function M.thingFactRows(it, placed)
	local rows = {}
	local e = it and it.e
	if not e then return rows end
	local pmap, px, py = player()
	local away, awaySub
	if it.map and it.map == pmap then
		UI.previewWhere = not it.pending and whereWords(it.placed, px, py, true, true) or nil
		if it.pending then
			away = "…"
		else
			local k, near, far = B.Place(it.placed, px, py)
			if k == "spot" then
				away = near and yards(near) or "Known"
			elseif k == "roams" then
				if near then away, awaySub = yards(near), "Roams" else away = "Roams" end
			elseif k == "area" then
				if near then
					local n, f = math.floor(near + 0.5), far and math.floor(far + 0.5) or nil
					if n == 0 then
						away = yards(0)
						awaySub = (f and f > 0) and ("within " .. yards(f)) or nil
					else
						away = yards(n)
						awaySub = (f and f > n) and ("to " .. yards(f)) or nil
					end
				else
					away = "In zone"
				end
			else
				away = "Unknown"
			end
		end
	end
	local when, on = FX.during(e)
	local holiday = when and ("%s, %s"):format(when, on and "on now" or "off") or nil
	local holidayTone = (when and not on) and "bad" or nil
	local function add(label, value, role, extra)
		local r = { label, value, role = role }
		if extra then
			for k, v in pairs(extra) do r[k] = v end
		end
		rows[#rows + 1] = r
	end
	local function addAway(role)
		add("Away", away, role, { sample = S.YARD_SAMPLE, hasSubSlot = true,
			sub = awaySub, subSample = "within " .. S.YARD_SAMPLE })
	end
	if e.npc then
		local word = B.Word(e)
		local cls = e.class or (e.claims and e.claims.class)
		local isRare = cls == "rare" or cls == "rareelite"
		local isUtility = word ~= "creature"
		local worth, skin, coin = M.killWorth(e.npc)
		local worthParts = {}
		if skin and skin > 0 then worthParts[#worthParts + 1] = "Skinning " .. money(skin, true) end
		if coin and coin > 0 then worthParts[#worthParts + 1] = "Coin " .. money(coin, true) end
		local worthSub = #worthParts > 0 and table.concat(worthParts, " · ") or nil
		local reaction = M.REACTION[e.reaction or 0]
		local hostileUtility = isUtility and e.reaction and e.reaction <= 3 or false
		local killedShown = false
		if not isUtility and not isRare then
			if worth then
				add("Kill worth", money(worth, true), "lead", { sub = worthSub })
				if away then addAway("secondary")
				elseif not it.map then add("Place", "not recorded", "secondary") end
				if holiday then add("Holiday", holiday, "secondary", { tone = holidayTone }) end
			elseif away then
				addAway("lead")
				if holiday then add("Holiday", holiday, "secondary", { tone = holidayTone }) end
			elseif e.kills > 0 then
				add("Killed", S.Count(e.kills), "lead")
				killedShown = true
				if not it.map then add("Place", "not recorded", "secondary") end
				if holiday then add("Holiday", holiday, "secondary", { tone = holidayTone }) end
			else
				if not it.map then add("Place", "not recorded", "lead") end
				if holiday then add("Holiday", holiday, it.map and "lead" or "secondary", { tone = holidayTone }) end
			end
		elseif isRare then
			if away then
				addAway("lead")
				if worth then add("Kill worth", money(worth, true), "secondary", { sub = worthSub }) end
				if holiday then add("Holiday", holiday, "secondary", { tone = holidayTone }) end
			elseif worth then
				add("Kill worth", money(worth, true), "lead", { sub = worthSub })
				if not it.map then add("Place", "not recorded", "secondary") end
				if holiday then add("Holiday", holiday, "secondary", { tone = holidayTone }) end
			elseif holiday then
				add("Holiday", holiday, "lead", { tone = holidayTone })
				if not it.map then add("Place", "not recorded", "secondary") end
			elseif not it.map then
				add("Place", "not recorded", "lead")
			elseif e.kills > 0 then
				add("Killed", S.Count(e.kills), "secondary")
				killedShown = true
			end
		else
			if away then
				addAway("lead")
				if hostileUtility then add("Reaction", reaction, "secondary", { tone = "bad" }) end
				if holiday then add("Holiday", holiday, "secondary", { tone = holidayTone }) end
				if worth then add("Kill worth", money(worth, true), "secondary", { sub = worthSub }) end
			elseif holiday then
				add("Holiday", holiday, "lead", { tone = holidayTone })
				if hostileUtility then add("Reaction", reaction, "secondary", { tone = "bad" }) end
				if not it.map then add("Place", "not recorded", "secondary") end
			elseif not it.map then
				add("Place", "not recorded", "lead")
				if hostileUtility then add("Reaction", reaction, "secondary", { tone = "bad" }) end
			elseif hostileUtility then
				add("Reaction", reaction, "secondary", { tone = "bad" })
			elseif worth then
				add("Kill worth", money(worth, true), "secondary", { sub = worthSub })
			end
		end
		if e.kills > 0 and not killedShown then add("Killed", S.Count(e.kills), "detail") end
		if reaction and not hostileUtility then add("Reaction", reaction, "detail") end
	else
		local openedShown = false
		if away then
			addAway("lead")
			if holiday then add("Holiday", holiday, "secondary", { tone = holidayTone }) end
		elseif holiday then
			add("Holiday", holiday, "lead", { tone = holidayTone })
			if not it.map then add("Place", "not recorded", "secondary") end
		elseif not it.map then
			add("Place", "not recorded", "lead")
		elseif (e.opened or 0) > 0 then
			add("Opened", S.Count(e.opened), "secondary")
			openedShown = true
		end
		if (e.opened or 0) > 0 and not openedShown then add("Opened", S.Count(e.opened), "detail") end
	end
	if e.unseen then
		add("", "Others only", "detail")
	elseif it.placed and it.placed.claimed then
		add("Place", "others'", "detail")
	end
	if it.map and it.map == pmap and not it.pending and placed and bs.walksUnknown(placed) then
		add("Roam", "working out", "detail")
	end
	if UI.heat and e.npc and it.map and not (UI.isFusedEntry and UI.isFusedEntry(e, it.map)) then
		local a = bs.heats[e.npc .. ":" .. it.map]
		local d = placed and placed.drawn
		if d == nil then
			d = (bs.E and bs.E.sub and bs.E.sub.e == e and bs.E.sub.map == it.map) and bs.E.drawn or false
		end
		local v = a and a.views and a.views[d] or nil
		if v then
			if v.most then add("Heat", ("%d of %d looks"):format(v.most[1], v.most[2]), "detail") end
			if v.empty > 0 then add("Empty", ("%s (%d+ looks)"):format(plural(v.empty, "spot", "spots"), UI.OCC_EMPTY), "detail") end
		elseif a == nil then
			add("Heat", "counting", "detail")
		else
			add("Heat", "no looks", "detail")
		end
	end
	return rows
end

-- an entry's sections: { { label, right, rows } }
M.SIDE = { A = "Alliance", H = "Horde" }
-- what a creature is, as our records read it: its levels (the range of every one read), and its
-- classification, creature type, unit class and PvP flag as last read; a type or class the game
-- does not name, no row (never its bare number)
function M.creatureRows(e)
	local rows = {}
	local lv = levels(e)
	if lv then rows[#rows + 1] = { key = "cr:level", kind = "fact", name = "Level", right = lv:gsub("^level ", "") } end
	if CLASS[e.class or ""] then rows[#rows + 1] = { key = "cr:class", kind = "fact", name = "Kind", right = CLASS[e.class] } end
	local ctype, uclass = M.typeName(e), e.uclass and R.ClassName(e.uclass)
	if ctype then rows[#rows + 1] = { key = "cr:type", kind = "fact", name = "Type", right = ctype } end
	if uclass then rows[#rows + 1] = { key = "cr:uclass", kind = "fact", name = "Class", right = uclass } end
	if e.pvp then rows[#rows + 1] = { key = "cr:pvp", kind = "fact", name = "PvP", right = "flagged" } end
	return rows
end
-- The press that targets a creature and marks it (the player's ask: "target and mark the NPC from the
-- compendium"): the game takes a target and a raid mark only from the player's press, so it is a macro on
-- a secure button (UI.press). Its target is the creature's name as the game's client gave it (its
-- tooltip, C.NpcGameName: never a player's record of it nor a stand-in), and the game's /targetexact
-- finds the nearest unit of that name, whichever one that is. The current target is cleared first, so a
-- name not in reach marks nothing (never the target held before); the mark is the skull (/tm 8), kept if
-- it is there already ("!"). The commands are the client's own words for them (R.SlashWord). nil when
-- the client has not named it, or a name a macro line cannot hold
function M.targetMacro(npc)
	local name = C.NpcGameName(npc)
	if not name then return nil end
	local clear, exact, mark = R.SlashWord("CLEARTARGET"), R.SlashWord("TARGET_EXACT"), R.SlashWord("TARGET_MARKER")
	if not (clear and exact and mark) or name:find("[\n;%[%]]") then return nil end
	return ("%s\n%s %s\n%s [@target,exists] !8"):format(clear, exact, name, mark)
end
-- our creature type's name as its row says it: the game's, never type 10 (the client's "Not
-- specified": a row that says nothing); nil when there is no row
M.NO_TYPE = 10
function M.typeName(e)
	return e.ctype and e.ctype ~= M.NO_TYPE and R.CreatureTypeName(e.ctype) or nil
end

local DT = " (Drop Tables)"
-- Keep positionless beta reports in source details, not in the book's live zone list.
function M.dropSourceRows(dt, prefix)
	local src = C.Claims.DropSource()
	if not src then return {} end
	local out = { { key = prefix .. ":src", kind = "fact", name = src.name, right = ("%d corpses"):format(dt.corpses), dim = true } }
	if dt.beta > 0 then
		out[#out + 1] = { key = prefix .. ":beta", kind = "fact", name = "Counted on the beta", right = ("%d of %d corpses"):format(dt.beta, dt.corpses), dim = true }
	end
	if dt.betaReports then
		for _, r in ipairs(dt.betaReports) do
			out[#out + 1] = { key = prefix .. ":betamap" .. r.map, kind = "fact", name = "Beta map " .. r.map .. " (no position)", right = ("%d killed"):format(r.kills), dim = true }
		end
	end
	out[#out + 1] = { key = prefix .. ":credits", kind = "door", name = "Credits", right = "", go = P.thing("credits:1"), icon = NOTE_ICON }
	return out
end
-- the share of a count of corpses that had loot on them, by EG Link's own rule (DATASETS.md):
-- (deaths - empty - unknown) / (deaths - unknown), and how many were looked at; nil with none
function M.shareOf(c)
	local looked = c and c.deaths - c.unknown or 0
	if looked <= 0 then return nil, 0 end
	return (looked - c.empty) / looked, looked
end
-- a corpse key's share, by EG Link's rule: its own; a |group key's (a group's empty counts corpses meant
-- for another member) from the same key without it, only with 10 corpses looked at. With quest q, the
-- counts for that quest (a quest item's chance is its quest's own): the key's for q; a |group key's from
-- the lone key's for q, else its whole count, each only with 10 looked at. nil where there is none to
-- say (a key with no kills: a node, skinning, a container)
function M.lootShare(key, l, q)
	if not l.group then
		if not q then return (M.shareOf(l)) end
		local qs = C.Claims.LootQuests(key)
		return (M.shareOf(qs and qs[q]))
	end
	local lone = key:gsub("|group", "")
	if q then
		local qs = C.Claims.LootQuests(lone)
		local share, looked = M.shareOf(qs and qs[q])
		if looked >= 10 then return share end
	end
	local share, looked = M.shareOf(C.Claims.Loot(lone))
	return looked >= 10 and share or nil
end
-- an item's expected drops a kill (the share of corpses with loot times its drops of the windows
-- opened), "31%"; "" with no share
function M.perKill(share, drops, windows)
	return share and windows > 0 and pct(share * drops / windows) or ""
end
-- how many of an item a drop held: its units over the drops whose units were counted ("3", "2.5");
-- "" for one each or none counted
function M.each(drops, quantity)
	if not (quantity and drops and drops > 0 and quantity > drops) then return "" end
	local n = quantity / drops
	return (n == math.floor(n) and "%d" or "%.1f"):format(n)
end
-- a section's columns (titles) and its rows' values (each row's cols), the columns no row has a value in
-- left out
function M.columns(titles, rows)
	local keep = {}
	for j in ipairs(titles) do
		for _, r in ipairs(rows) do if r.cols and (r.cols[j] or "") ~= "" then keep[#keep + 1] = j break end end
	end
	local out = {}
	for _, j in ipairs(keep) do out[#out + 1] = titles[j] end
	for _, r in ipairs(rows) do
		if r.cols then
			local v = {}
			for _, j in ipairs(keep) do v[#v + 1] = r.cols[j] or "" end
			r.cols = v
		end
	end
	return out
end
-- a row of another's thing as values in columns: the values, then where it is (the row's own words)
function M.valuesRow(row, values)
	values[#values + 1] = row.right or ""
	row.cols, row.right = values, ""
	return row
end
-- a corpse key's corpses as rows of values over its drops: with loot of those looked at, and those the
-- game said nothing of; a group's only its corpses (its empty overcounts)
function M.corpseRows(key, l)
	if l.deaths <= 0 then return {} end
	if l.group then return { { key = "ckills:" .. key, kind = "fact", name = "Corpses", right = tostring(l.deaths), dim = true } } end
	local rows, looked = {}, l.deaths - l.unknown
	if looked > 0 then rows[1] = { key = "ckills:" .. key, kind = "fact", name = "With loot", right = ("%d of %d"):format(looked - l.empty, looked), dim = true } end
	if l.unknown > 0 then rows[#rows + 1] = { key = "cunknown:" .. key, kind = "fact", name = "Unknown", right = tostring(l.unknown), dim = true } end
	return rows
end
-- Drop Tables' corpses of a creature, its solo kills apart from its groups' (a group's corpse meant for
-- another member is not lootable to the one counting): dt.solo, and the groups' as the whole less it
function M.dropGroups(dt)
	local s, held = dt.solo, {}
	for _, it in ipairs(s.items) do held[it.item] = it end
	local items = {}
	for _, it in ipairs(dt.items) do
		local mine = held[it.item]
		local d, q = it.drops - (mine and mine.drops or 0), it.qty - (mine and mine.qty or 0)
		if d > 0 then items[#items + 1] = { item = it.item, drops = d, qty = q } end
	end
	return { kills = dt.kills - s.kills, lootable = dt.lootable - s.lootable, opened = dt.opened - s.opened, items = items }
end
-- the solo kills' share with loot, nil with none
function M.dropShare(dt) return dt.solo.kills > 0 and dt.solo.lootable / dt.solo.kills or nil end
-- the solo corpses as rows of values: with loot, and its coin a kill (its copper over its corpses opened,
-- times the share) and its corpses opened with coin
function M.dropCorpseRows(dt)
	local s, rows, share = dt.solo, {}, M.dropShare(dt)
	if s.kills > 0 then rows[1] = { key = "cdt:kills", kind = "fact", name = "With loot", right = ("%d of %d"):format(s.lootable, s.kills), dim = true } end
	if share and s.opened > 0 and s.copper > 0 then
		rows[#rows + 1] = { key = "cdt:coin", kind = "fact", name = "Coin a kill", icon = COIN_ICON, dim = true, right = money(s.copper / s.opened * share) }
		rows[#rows + 1] = { key = "cdt:withcoin", kind = "fact", name = "With coin", dim = true, right = ("%d of %d"):format(s.coin, s.opened) }
	end
	return rows
end
-- a loot claim's way past what it is ("Dropped by", "Drops"): its quest's drops, a group's corpses
-- and a talent's rank (Bountiful Harvest, Luremaster) apart (each key of Claims.lua's a way of its own)
function M.lootWay(l)
	return (l.quest and ", on its quest" or "") .. (l.group and ", in groups" or "")
		.. (l.harvest and (", Bountiful Harvest %d"):format(l.harvest) or "")
		.. (l.luremaster and (", Luremaster %d"):format(l.luremaster) or "")
end
-- the quest items of a |quest key: { [item] = { quest... } }, each item a quest the creature was tied to
-- asks for (its objectives, others' records) and whose own counts hold it; {} for any other key
function M.questItems(key, l)
	local out = {}
	local qs = l.quest and C.Claims.LootQuests(key)
	for q, lq in pairs(qs or {}) do
		local c = C.Claims.Quest(q)
		for _, o in ipairs(c and c.objectives or {}) do
			if o.kind == "item" and o.id then
				for _, it in ipairs(lq.items) do
					if it.item == o.id then
						out[o.id] = out[o.id] or {}
						table.insert(out[o.id], q)
					end
				end
			end
		end
	end
	for _, list in pairs(out) do table.sort(list) end
	return out
end
-- The same eligible windows feed the page and the agent's item lookup.
function M.itemWindowCounts(id, key, l, got)
	local counts = {}
	local asked = M.questItems(key, l)[id]
	if not asked then
		return { { got = got, windows = l.windows, share = not got.quest and M.lootShare(key, l) or nil } }
	end
	local qs = C.Claims.LootQuests(key)
	for _, q in ipairs(asked) do
		for _, it in ipairs(qs[q].items) do
			if it.item == id then
				counts[#counts + 1] = { quest = q, got = it, windows = qs[q].windows, share = M.lootShare(key, l, q) }
			end
		end
	end
	return counts
end
-- a quest's name for a label: the game's, else others' records', else "a quest"
function M.questLabel(q)
	local c = C.Claims.Quest(q)
	return questTitle(q) or (c and c.title) or "a quest"
end
M.LOOT_COLS = { "Looted", "A kill", "Each" }
-- What other players' windows of one thing held (Claims.lua's loot keys of it: a creature's corpses,
-- an object's or a container's windows, each gathering, skinning or opening spell's), a section a way
-- (base: what the thing's own windows are called, "Drops"): its corpses first (M.corpseRows), then each
-- item's values: its windows of those opened, what that is a kill (M.perKill) and how many a drop held
-- (M.each). A quest item of a |quest key (M.questItems) is under its quest's own section, by that
-- quest's counts, never the key's, which mix every quest's kills. Ways the words cannot tell apart (two
-- ranks of one spell) are one section, their windows added (and then no share a kill: each key's
-- corpses are its own). Each item row carries n, its windows; each label ends in suffix (whose: ""
-- where the page says it once, M.EG where How we know shows each record apart). Returns the sections.
function M.claimLootSections(side, id, base, suffix)
	local by, order = {}, {}
	local function way(label)
		local w = by[label]
		if not w then
			w = { windows = 0, drops = {}, units = {}, counted = {}, keys = 0, corpses = {}, flagged = {} }
			by[label], order[#order + 1] = w, label
		end
		return w
	end
	local function add(w, windows, items, skip)
		w.windows = w.windows + windows
		for _, it in ipairs(items) do
			if not (skip and skip[it.item]) then
				w.drops[it.item] = (w.drops[it.item] or 0) + it.drops
				w.units[it.item] = (w.units[it.item] or 0) + it.quantity
				w.counted[it.item] = (w.counted[it.item] or 0) + it.drops - it.shared
			end
		end
	end
	for _, key in ipairs(C.Claims.LootOf(side, id)) do
		local l = C.Claims.Loot(key)
		if l and l.windows > 0 then
			local label = (l.spell and verb(R.SpellName(l.spell) or "Gathered") or base) .. M.lootWay(l)
			local asked = M.questItems(key, l)
			local w = way(label)
			w.keys = w.keys + 1
			w.share, w.corpses = M.lootShare(key, l), M.corpseRows(key, l)
			add(w, l.windows, l.items, asked)
			-- an item EG Link flagged a quest item and no quest's own counts here hold: no share a kill
			for _, it in ipairs(l.items) do if it.quest and not asked[it.item] then w.flagged[it.item] = true end end
			-- each quest's items by its own counts
			local qs = C.Claims.LootQuests(key) or {}
			local quests = {}
			for _, list in pairs(asked) do for _, q in ipairs(list) do quests[q] = true end end
			for q in pairs(quests) do
				local lq = qs[q]
				local only = {}
				for _, it in ipairs(lq.items) do
					local wanted = false
					for _, aq in ipairs(asked[it.item] or {}) do if aq == q then wanted = true end end
					if wanted then only[#only + 1] = it end
				end
				local qw = way(("%s, for %s"):format(label, M.questLabel(q)))
				qw.keys = qw.keys + 1
				qw.share = M.lootShare(key, l, q)
				add(qw, lq.windows, only)
			end
		end
	end
	table.sort(order)
	local out = {}
	for _, label in ipairs(order) do
		local w, items = by[label], {}
		local share = w.keys == 1 and w.share or nil
		for item in pairs(w.drops) do items[#items + 1] = item end
		table.sort(items, function(a, b) return w.drops[a] > w.drops[b] or (w.drops[a] == w.drops[b] and a < b) end)
		local rows = {}
		if w.keys == 1 then for _, r in ipairs(w.corpses) do rows[#rows + 1] = r end end
		for _, item in ipairs(items) do
			rows[#rows + 1] = itemRow(item, "", { dim = true, n = w.drops[item], cols = { ("%d of %d"):format(w.drops[item], w.windows),
				M.perKill(not w.flagged[item] and share or nil, w.drops[item], w.windows),
				M.each(w.counted[item], w.units[item]) } })
		end
		if #rows > 0 then out[#out + 1] = { label = label .. (suffix or ""), right = "", cols = M.columns(M.LOOT_COLS, rows), rows = rows } end
	end
	return out
end

-- The Credits page: every source the Compendium reads besides Harvest, its licence, the line it asks
-- to be credited with, and its link
function M.creditSections()
	local out = {}
	for i, cr in ipairs(C.Claims.CREDITS()) do
		out[#out + 1] = { label = cr.name, right = cr.licence, kind = "facts", rows = {
			{ key = "credit:" .. i .. ":line", kind = "fact", name = cr.line, right = "" },
			{ key = "credit:" .. i .. ":link", kind = "fact", name = cr.link, right = "", dim = true } } }
	end
	out[#out + 1] = { label = "Harvest", right = "yours", kind = "facts", rows = {
		{ key = "credit:harvest", kind = "fact", name = "What your own play recorded (Harvest's journal): CC BY-SA 4.0 as this companion publishes it", right = "" } } }
	return out
end

-- a quest's title, from the game, else other players' records
local function questName(q)
	local c = C.Claims.Quest(q)
	return questTitle(q) or (c and c.title) or ("quest %d"):format(q)
end
-- whether this character, and another of the player's, knows recipe spell (below)
local knownBy
-- The catalog's facts of a recipe (tools/make_profession_spells.py; the design,
-- player/research/profession-catalog-design-2026-12-08.md): the skill it needs (its lesson's rank,
-- else its pattern's; nil when neither is recorded), and its run: Blizzard's group, { name, order,
-- season } (Season of Discovery's copies one group, ordered last), "Other" for a recipe in none
local OTHER_GROUP = { "Other", 99998 }
function M.recipeSkill(spell) return C.RecipeSkill and C.RecipeSkill[spell] or nil end
function M.recipeGroupOf(spell)
	local g = C.RecipeGroup and C.RecipeGroup[spell]
	local info = g and C.RecipeGroups and C.RecipeGroups[g]
	if not info then return 0, OTHER_GROUP end
	return g, info
end
-- a recipe's picture: what it makes, else its own spell's (an enchant's)
function M.recipeIcon(spell)
	local made = C.Recipes[spell][2][1]
	return made and R.ItemIcon(made) or R.SpellIcon(spell) or NO_ICON
end
-- A spell is the recipe: even an enchant without an output item has a name and a page. Its right
-- the first way to learn it, short (M.learnShort: "Gorhak", "pattern, Gorhak", "teacher not known");
-- its icon what it makes, its mark that this character knows it
function M.recipeRow(spell, right)
	local key = "recipe:" .. spell
	return { key = key, name = C.Recipes[spell][1], right = right or M.learnShort(spell), icon = M.recipeIcon(spell),
		mark = (knownBy(spell)), link = { spell = spell }, go = P.thing(key) }
end
-- All entry points use the same distinction: a cast can prove the recipe but
-- cannot identify a teacher; a pattern in the client does not prove a lesson.
function M.recipeWitness(spell)
	local baked = C.Recipes[spell][4]
	if baked then return baked end
	if bs.book.crafts and bs.book.crafts[spell] then return "Cast by a player" end
	for _, known in pairs(bs.book.recipes or {}) do
		if known[spell] then return "Known by a player" end
	end
	if bs.book.trainerSpells and bs.book.trainerSpells[spell] then return "Trainer offered" end
end
function M.recipeAnswer(spell)
	local tutors = {}
	for _, id in ipairs(C.RecipeTrainers[spell] or {}) do tutors[id] = true end
	for id in pairs(bs.book.trainerSpells and bs.book.trainerSpells[spell] or {}) do tutors[id] = true end
	return { witness=M.recipeWitness(spell), listedBy=tutors,
		patterns=C.RecipePatterns[spell], official=C.RecipeNotices[spell],
		noticeSource=C.RecipeNotices[spell] and C.RecipeNoticeSource }
end
function M.recipeRows(ids, right)
	local rows = {}
	for _, spell in ipairs(ids or {}) do rows[#rows + 1] = M.recipeRow(spell, right) end
	return rows
end
-- The game can answer a schematic after its profession data finishes loading.
M.recipes = {}
function M.recipe(spell)
	if not M.recipes[spell] then M.recipes[spell] = R.Recipe(spell) end
	return M.recipes[spell]
end
-- what an item is, as the game says it (the design: what it is first, as a creature's or a quest's):
-- its tooltip, Core's block (Style.ItemTip, the one read of the item: it asks the game for one it
-- has not sent); {} while the game has not answered (its arrival draws the page again)
function M.itemRows(id)
	local rows = {}
	local lines = R.ItemTip(id)
	if #lines == 0 then
		M.askedItems[id] = M.askedItems[id] or true
		return rows
	end
	rows[1] = { note = "", tip = lines, key = "it:tip" }
	return rows
end
-- What the characters' crafting made of item id (Book's b.made, b.crafts): how many times it was made
-- and how many in all; each recipe crafted whose schematic makes it (the game's), its profession, how
-- many times, the ranks it was crafted at and its colour the last time (the game's name), and where it
-- was crafted; the variants of it looted (Book's b.variants: each by the game's name of its link, how
-- many seen)
function M.craftSections(id)
	local out = {}
	-- this character's own, then the other characters' together, labelled
	local function split(per, add)
		local mine, theirs = per and per[me()], nil
		for who, x in pairs(per or {}) do
			if who ~= me() then theirs = theirs or {} add(theirs, x) end
		end
		return mine, theirs
	end
	local function madeRows(m, prefix)
		return { { key = prefix .. "n", kind = "fact", name = "Made", right = tostring(m.n) }, { key = prefix .. "units", kind = "fact", name = "Units", right = tostring(m.units) } }
	end
	local made, madeTheirs = split(bs.book.made and bs.book.made[id], function(to, x) to.n, to.units = (to.n or 0) + x.n, (to.units or 0) + x.units end)
	if made then out[#out + 1] = { label = "Made", right = "", kind = "facts", rows = madeRows(made, "made:") } end
	if madeTheirs then out[#out + 1] = { label = "Made" .. M.ANOTHER, right = "", kind = "facts", rows = madeRows(madeTheirs, "made:o:") } end
	-- each recipe whose schematic makes it: profession, times, the ranks crafted at; this character's
	-- colour of it the last time it crafted it (another's never: a colour is its crafter's then)
	local mine, theirs, places = {}, {}, {}
	for spell, per in pairs(bs.book.crafts or {}) do
		local r = M.recipe(spell)
		if r and r.makes == id then
			local name = R.SpellName(spell) or r.name or "A recipe the game has not named"
			local function ranks(c) return c.lo and (c.lo == c.hi and tostring(c.lo) or ("%d-%d"):format(c.lo, c.hi)) or "" end
			local c, o = split(per, function(to, x)
				to.n, to.line = (to.n or 0) + x.n, to.line or x.line
				if x.lo then to.lo, to.hi = math.min(to.lo or x.lo, x.lo), math.max(to.hi or x.hi, x.hi) end
			end)
			if c then
				mine[#mine + 1] = { key = "craft:" .. spell, name = name, right = "", link = { spell = spell },
					cols = { c.line and R.SkillLineName(c.line) or "", tostring(c.n), ranks(c), c.color and R.CraftColorName(c.color) or "" } }
			end
			if o then
				theirs[#theirs + 1] = { key = "craft:o:" .. spell, name = name, right = "", link = { spell = spell },
					cols = { o.line and R.SkillLineName(o.line) or "", tostring(o.n), ranks(o) } }
			end
			for _, x in pairs(per) do
				for _, pr in ipairs(M.placeRows("craft:" .. spell .. ":", x.places, name, nil)) do places[pr.key] = pr end
			end
		end
	end
	local byName = function(a, b) return a.name < b.name or (a.name == b.name and a.key < b.key) end
	table.sort(mine, byName)
	table.sort(theirs, byName)
	if #mine > 0 then out[#out + 1] = { label = "Crafted", right = "", rows = mine, cols = M.columns({ "Profession", "Times", "Ranks", "Colour last" }, mine) } end
	if #theirs > 0 then out[#out + 1] = { label = "Crafted" .. M.ANOTHER, right = "", rows = theirs, cols = M.columns({ "Profession", "Times", "Ranks" }, theirs) } end
	local where = {}
	for _, pr in pairs(places) do where[#where + 1] = pr end
	table.sort(where, byName)
	if #where > 0 then out[#out + 1] = { label = "Where crafted", right = tostring(#where), rows = where } end
	local rows = {}
	for k, v in pairs(bs.book.variants and bs.book.variants[id] or {}) do
		-- the link's bonus IDs: their count, then each
		local bonus = {}
		for b in tostring(v.bonus or ""):gmatch("%d+") do bonus[#bonus + 1] = b end
		local link = ("item:%d::::::%s::::::%s"):format(id, v.suffix or "", #bonus > 0 and (#bonus .. ":" .. table.concat(bonus, ":")) or "")
		rows[#rows + 1] = { key = "variant:" .. k, name = R.ItemLinkName(link) or "A variant the game has not named", right = "",
			cols = { tostring(v.n) }, link = { item = id } }
	end
	table.sort(rows, function(a, b) return a.name < b.name or (a.name == b.name and a.key < b.key) end)
	if #rows > 0 then out[#out + 1] = { label = "Variants seen", right = "", rows = rows, cols = { "Seen" } } end
	return out
end
-- an item's page (the design of 2026-12-08, player/research/presence-user-first-2026-12-08.md): what
-- it is (the game's tooltip), then Get it (what the player can do to have one, most direct way first;
-- "not known" said once, on the part no record answers), then what is theirs of it, its price, the
-- recipes it goes into, their crafting of it; How we know last, a door to where each fact came from.
-- The lists behind a way (every creature that dropped it, every seller) are a level down: a way's row
-- is a door to the one thing that does it, or to the list of them (M.waySections, by its way)
function M.itemSections(id)
	local out = {}
	local own = M.itemRows(id)
	if #own > 0 then out[1] = { label = "Item", right = "", rows = own } end
	-- (the ways as last made; none before the first: Get it says it is checking)
	local waySections = M.itemWays(id)
	out[#out + 1] = M.getItSection(id, waySections)
	-- yours, each place apart: in the bags (a door to Sell when openable, else a fact), equipped,
	-- in the bank (its age said while it is shut, MK.bankAge), and active auctions up.
	-- Actionable Sell door stands first, passive holdings below, so doors and facts never interleave.
	local yoursRows = {}
	local held = WC.LiveValue.Held(id)
	local Comp = Src.Companion()
	local sellLink = Comp and Comp.CanOpen and Comp.CanOpen("selling", id) and { kind = "link", open = "selling", arg = id, name = "Sell" } or nil
	if held and held.bags > 0 and sellLink then
		yoursRows[#yoursRows + 1] = { key = "yours:bags", kind = "door", name = ("%d in bags"):format(held.bags), right = "", atlas = "bags-icon", go = sellLink }
	end
	if held and held.worn > 0 then yoursRows[#yoursRows + 1] = { key = "yours:worn", kind = "fact", name = ("%d equipped"):format(held.worn), right = "", atlas = "bags-icon" } end
	if held and held.bags > 0 and not sellLink then
		yoursRows[#yoursRows + 1] = { key = "yours:bags", kind = "fact", name = ("%d in bags"):format(held.bags), right = "", atlas = "bags-icon" }
	end
	if held and (held.bank or 0) > 0 then yoursRows[#yoursRows + 1] = { key = "yours:bank", kind = "fact", name = ("%d in bank"):format(held.bank), right = MK.bankAge() or "", atlas = "bags-icon" } end
	local T = Src.Trade()
	local up = 0
	for _, a in pairs(T and T.Listings and T.Listings() or {}) do
		if type(a) == "table" and a.status == "active" and a.id == id then up = up + (a.units or 1) end
	end
	if up > 0 then yoursRows[#yoursRows + 1] = { key = "yours:up", kind = "fact", name = ("%d up at the house"):format(up), right = "", atlas = "Auctioneer" } end
	if #yoursRows > 0 then out[#out + 1] = { label = "Yours", right = "", rows = yoursRows } end
	-- its price at each house read: the reads as a chart, the facts as rows; a house never read a gap
	local Mk = Src.Market()
	if Mk then
		local q = MK.visit
		if not (q and q.id == id and q.ent == nav:Top()) then q = nil end
		local f = MK.facts(q and q.house or MK.house(), id, true)
		local rows = {}
		if q then
			rows[1] = { key = "price:quote", note = MK.quoteWords(q) }
			rows[2] = { key = "price:refresh", kind = "command", name = "Refresh price", dim = q.wait,
				act = not q.wait and function() if MK.visit == q then MK.priceVisit(q.ent, true) end end or nil }
		end
		-- History and the shop are destinations, independent of a pending or empty listing check.
		if q or f.count > 0 then
			rows[#rows + 1] = { key = "price:history", name = "History", right = plural(f.count, "scan", "scans"), go = P.chart(id, q and q.house) }
			if (q or f.cheapest) and Comp and Comp.CanOpen and Comp.CanOpen("buy", id) then
				rows[#rows + 1] = { key = "price:now", name = "View listings", right = q and "" or ("Last scan: %s, %d up"):format(money(f.cheapest), f.up),
					go = { kind = "link", open = "buy", arg = id, name = "Buy" } }
			end
			out[#out + 1] = { label = "Price", right = q and MK.quoteLabel(q) or f.read and MK.ago(f.read) or "", rows = rows }
		end
		-- when it sells: the units seen leaving the house, by the part of the day of the read that saw
		-- them gone (a read sees what left since the one before, so a part of the day is when it was seen)
		local parts, gone = { 0, 0, 0, 0 }, 0
		for _, r in ipairs(Mk.Series(MK.house(), id)) do
			if (r.gone or 0) > 0 then
				local hour = tonumber(date("%H", r.taken)) or 0
				local k = math.floor(hour / 6) + 1
				parts[k], gone = parts[k] + r.gone, gone + r.gone
			end
		end
		-- drawn as the day itself: four bars on a 0 to 24 axis, each with its count of units (four
		-- rows of "Night, 0 to 6 ... 26%" were "hard to parse"; a share of a few units claims more than
		-- the sample holds, so the counts)
		if gone > 0 then
			out[#out + 1] = { label = "When it sells", right = plural(gone, "unit seen gone", "units seen gone"),
				rows = { { note = "", bars = parts, key = "sells:bars" } } }
		end
		local gaps = {}
		for _, h in ipairs(MK.houses()) do
			if #Mk.Series(h, id) == 0 then gaps[#gaps + 1] = { key = "gap:house:" .. h, kind = "fact", name = ("%s house"):format(h), right = "never read" } end
		end
		MK.gaps = gaps
	end
	-- a pattern's recipes: what reading it teaches, and what Blizzard said of learning from it
	local teaches = M.teachesSection(id)
	if teaches then out[#out + 1] = teaches end
	-- the trainers whose lists hold it (no way to get it: a way to learn it)
	for _, s2 in ipairs(waySections or {}) do if not s2.way and s2.label == "Taught by" then out[#out + 1] = s2 end end
	-- the recipes that take it (the client's), then those the player's characters know (the game's own
	-- schematic of each); what makes it is Get it's
	if C.RecipesUsing[id] then out[#out + 1] = { label = "Used in", right = tostring(#C.RecipesUsing[id]), rows = M.recipeRows(C.RecipesUsing[id]) } end
	local used, seenRecipe = {}, {}
	for _, known in pairs(bs.book.recipes or {}) do
		for spell in pairs(known) do
			if not seenRecipe[spell] then
				seenRecipe[spell] = true
				local r = M.recipe(spell)
				if r and r.takes[id] then
					used[#used + 1] = { key = "usedin:" .. spell, name = r.name or ("Recipe " .. spell), right = ("%d each"):format(r.takes[id]),
						link = r.makes and { item = r.makes } or nil, go = r.makes and P.thing("item:" .. r.makes) or nil }
				end
			end
		end
	end
	table.sort(used, function(x, y) return x.name < y.name end)
	if #used > 0 then out[#out + 1] = { label = "Used in", right = tostring(#used), rows = used } end
	-- the quests that ask for it (other players' records of the quest cache: an objective, never a reward)
	local asking = {}
	for _, a in ipairs(C.Claims.QuestsAsking(id)) do
		asking[#asking + 1] = { key = "askedby:" .. a.quest, name = questName(a.quest), right = ("%d needed"):format(a.amount),
			atlas = ART.quest, link = { quest = a.quest }, go = P.thing("quest:" .. a.quest) }
	end
	if #asking > 0 then out[#out + 1] = { label = "Quests that ask for it", right = tostring(#asking), rows = asking } end
	for _, s2 in ipairs(M.craftSections(id)) do out[#out + 1] = s2 end
	-- what it holds itself (other players' opening of it): no way to get it, so on the page
	for _, s2 in ipairs(waySections or {}) do if not s2.way and s2.label ~= "Taught by" then out[#out + 1] = s2 end end
	if MK.gaps and #MK.gaps > 0 then out[#out + 1] = { label = "To fill in", right = "", kind = "facts", rows = MK.gaps } end
	MK.gaps = nil
	out[#out + 1] = M.howDoorSection(id)
	return out
end

-- Every source of item id, as sections of rows, each section's way its kind (M.GET_KEY's keys; nil:
-- not a way to get it, kept on the item's page; "how": where the facts came from, How we know's):
-- Harvest's own records (the book's vendors, corpses, what objects gave), then other players'
-- (claimItemSections). A row's src names the thing behind it ("npc:12", "object:3", "item:5",
-- "zone:1443"), n how many it gave there and cost its price, so Get it counts each thing once
-- whatever lists name it.
local GATHER_WAY = { [182] = "herb", [186] = "mine" }
-- a way of loot by the words of its spell (Book's verbs: the game's names, in English)
local VERB_WAY = { { "^Skinned", "skin" }, { "^Mined", "mine" }, { "^Herbs gathered", "herb" }, { "^Pickpocketed", "pick" },
	{ "^Opened", "open" }, { "^Fished", "fish" } }
function M.wayOfVerb(words, default)
	for _, v in ipairs(VERB_WAY) do
		if (words or ""):find(v[1]) then return v[2] end
	end
	return default
end
-- the gathering spells' ranks by ID, for a spell the game has not named (its names are the
-- client's language's): Herb Gathering, Mining, Skinning, Pick Pocket
local SPELL_WAY = { [2366] = "herb", [2368] = "herb", [3570] = "herb", [11993] = "herb", [2575] = "mine", [2576] = "mine",
	[3564] = "mine", [10248] = "mine", [8613] = "skin", [8617] = "skin", [8618] = "skin", [10768] = "skin", [921] = "pick" }
-- a loot key's way (Claims.Loot's): a corpse a drop, an object's plain loot found in it, a container's
-- inside, fishing, a spell's by its verb
function M.lootKind(l)
	if l.side == "item" then return "inside" end
	if l.side == "fishing" then return "fish" end
	local plain = l.side == "npc" and "drop" or "open"
	if l.spell then return M.wayOfVerb(verb(R.SpellName(l.spell) or ""), SPELL_WAY[l.spell] or plain) end
	return plain
end
-- An item's sources can be a thousand rows. One sliced job serves every reader.
-- Open navigation entries retain results. Jobs retain their inputs until completion.
bs.ways = bs.ways or setmetatable({}, { __mode = "v" })
bs.wayReaders = bs.wayReaders or setmetatable({}, { __mode = "k" })
bs.pendingWays = bs.pendingWays or {}
local ways, readers, pendingWays = bs.ways, bs.wayReaders, bs.pendingWays
-- whether made ways a and b say the same: each value the same, a table's by what it holds (a
-- section's rows, a row's columns, door and place, a few levels down; an entry the same one), never
-- what the layout wrote on a row it laid (its table's columns, whether it took two lines)
local LAID = { colG = true, colW = true, two = true }
local function same(a, b, depth)
	if a == b then return true end
	if type(a) ~= "table" or type(b) ~= "table" or depth == 0 then return false end
	for k, v in pairs(a) do if not LAID[k] and not same(v, b[k], depth - 1) then return false end end
	for k in pairs(b) do if not LAID[k] and a[k] == nil then return false end end
	return true
end
-- the item a page is of (its page, a way's level or its list, How we know), nil for another page
local function itemOf(place)
	local side, id = tostring(place.key or place.arg or ""):match("^(%a+):(%d+)")
	if side == "item" or side == "known" or M.GET_SIDE[side] then return tonumber(id) end
end
M.itemOf = itemOf
function M.retainWays(owner, place)
	local id = itemOf(place)
	if not (owner and id) then return end
	local w = ways[id] or {}
	ways[id] = w
	local held = readers[owner] or {}
	readers[owner], held[id] = held, w
end
function M.waysPending()
	if next(pendingWays) ~= nil then return true end
	if C.Ready() and not FX.localItemsReady() then
		for _, w in pairs(ways) do
			if w.sections and w.sections.localPending then return true end
		end
	end
	return false
end
function M.itemWays(id)
	local top = nav:Top()
	if itemOf(top.place) == id then M.retainWays(top, top.place) end
	local w = ways[id] or {}
	ways[id] = w
	local localReady = FX.localItemsReady()
	local itemRev = FX.itemRevision[id] or 0
	local loot = Src.Loot()
	local lootRevision = loot and loot.revision
	local holdingBook = C.Holding("book")
	local evidence = M.itemFacts(id).evidence or ""
	local map, x, y = player()
	local names = C.NpcRevision()
	local cur = w.sections
	local need = not cur
		or w.localReady ~= localReady
		or w.itemRev ~= itemRev or w.lootRevision ~= lootRevision
		or w.evidence ~= evidence
		or (cur.deferredClaim and C.Ready() and not holdingBook)
		or (cur.pendingPlace and w.solves ~= C.BookSolves)
		or (cur.hasNpc and w.names ~= names)
		or (cur.hasThing and (w.map ~= map or w.x ~= x or w.y ~= y))
	if not w.job and need then
		w.localReady, w.itemRev, w.lootRevision, w.evidence = localReady, itemRev, lootRevision, evidence
		w.solves, w.names, w.map, w.x, w.y = C.BookSolves, names, map, x, y
		pendingWays[id] = w
		w.job = coroutine.create(function()
			local function pace() if spent() then coroutine.yield() end end
			local made = M.itemWaySections(id, pace)
			-- the words of its tables measured ahead (the layout's memo of them: a table's columns are as
			-- wide as its widest value, every row's measured before one is drawn: Linen Cloth's 398
			-- creatures were 11 ms of the push into their list)
			for _, sec in ipairs(made) do
				if sec.cols and bs.page then
					for _, r in ipairs(sec.rows) do
						pace()
						for _, v in ipairs(r.cols or {}) do UI.measureText("caption", v, 0) end
						UI.longestWord(r.name)
					end
				end
			end
			-- each way's things for Get it, made with them (M.waySources: a thousand rows gathered and
			-- sorted, most of a frame when the page was drawn with them)
			made.by = M.waySources(made)
			-- (said again as it was: nothing to draw)
			local was = w.sections
			if was and was.localPending == made.localPending and was.deferredClaim == made.deferredClaim and #was == #made then
				for i, sec in ipairs(made) do
					pace()
					if not same(sec, was[i], 8) then return made end
				end
				return was
			end
			return made
		end)
		C.BookWork()
	end
	return w.sections
end
-- the jobs' slice: true once ways the page shows were made saying something else (drawn again)
function M.waysWork()
	local drawn, shown = false, itemOf(nav:Top().place)
	for id, w in pairs(pendingWays) do
		local job = w.job
		if job and not spent() then
			local ok, made = coroutine.resume(job)
			if not ok then
				w.job, pendingWays[id] = nil, nil
				error(made, 0)
			end
			if coroutine.status(job) == "dead" then
				w.job, pendingWays[id] = nil, nil
				if made ~= w.sections then
					w.sections = made
					drawn = drawn or id == shown
				end
			end
		end
	end
	return drawn, next(pendingWays) ~= nil
end
-- the page's one status while a page waits on an item's ways (L, the readers): before the journal's
-- reader so packed per-item facts finish immediately without waiting on unrelated global work
L.reader("ways", { words = "Finding where it comes from",
	pending = function(ent)
		local w = ways[itemOf(ent.place) or false]
		return w ~= nil and w.job ~= nil and (w.sections == nil or w.sections.localPending)
	end,
	progress = function() return 0, 1 end,
	work = function() return M.waysWork() end }, 2)
function M.itemWaySections(id, pace)
	local localPending = not FX.localItemsReady()
	local deferred = not C.Ready() or C.Holding("book")
	local out = { localPending = localPending }
	local function section(label, rows, way)
		if #rows == 0 then return end
		table.sort(rows, byDistance)
		out[#out + 1] = { label = label, right = tostring(#rows), rows = rows, way = way }
	end
	local sells, drops, teaches, ways = {}, {}, {}, {}
	local gave = { mine = {}, herb = {}, fish = {}, open = {}, drop = {} }
	local D = Src.Loot()
	local thingRow = M.thingRows(pace)
	-- the local entries that ever named it (FX.byItem) and the creatures whose loot holds it (Loot's givers)
	for _, e in ipairs(FX.byItem[id] or {}) do
		local function row(right, n)
			local it = thingRow(e.npc and { npc = e.npc } or { object = e.object }, right)
			it.src, it.n, it.cost = keyOf(e), n, right
			return it
		end
		for _, w in ipairs(e.vendor and e.vendor.rows or {}) do
			if w.item == id then sells[#sells + 1] = row(price(w)) break end
		end
		for _, w in ipairs(e.trainer and e.trainer.rows or {}) do
			if w.item == id then teaches[#teaches + 1] = row(nil) break end
		end
		if e.gave and e.gave[id] then
			local list = gave[e.npc and "drop" or e.fish and "fish" or GATHER_WAY[e.gather or 0] or "open"]
			list[#list + 1] = row(("%d in all"):format(e.gave[id]), e.gave[id])
		end
	end
	for _, npc in ipairs(D and D.Givers and D.Givers(id) or {}) do
		local mob = D.Mob(npc)
		for i, ms in ipairs(mob and mob.sections or {}) do
			for _, d in ipairs(ms.drops or {}) do
				local over = d.of or ms.times
				if d.id == id then
					local label = verb(ms.label)
					local way = i == 1 and drops or (ways[label] or {})
					ways[label] = i > 1 and way or ways[label]
					local right = ("%s of %d"):format(pct(d.n / math.max(1, over)), over)
					local it = thingRow({ npc = npc }, right)
					it.src, it.n, it.cost = "npc:" .. npc, d.n, right
					way[#way + 1] = it
					break
				end
			end
		end
	end
	-- a vendor the evidence pack says the player saw selling it, whose record this journal lacks
	local had = {}
	for _, r in ipairs(sells) do had[r.src] = true end
	for _, npc in ipairs(M.itemFacts(id).vendors) do
		if not had["npc:" .. npc] then
			had["npc:" .. npc] = true
			local r = thingRow({ npc = npc })
			r.src = "npc:" .. npc
			sells[#sells + 1] = r
		end
	end
	section("Sold by", sells, "sell")
	section("Dropped by", drops, "drop")
	local wayNames = {}
	for label in pairs(ways) do wayNames[#wayNames + 1] = label end
	table.sort(wayNames)
	for _, label in ipairs(wayNames) do section(label .. " from", ways[label], M.wayOfVerb(label, "drop")) end
	section("Mined from", gave.mine, "mine")
	section("Herbs gathered from", gave.herb, "herb")
	section("Fished from", gave.fish, "fish")
	section("Comes from", gave.open, "open")
	section("Gave", gave.drop, "drop")
	section("Taught by", teaches, nil)
	for _, s2 in ipairs(M.claimItemSections(id, thingRow, pace)) do out[#out + 1] = s2 end
	for _, sec in ipairs(out) do
		for _, r in ipairs(sec.rows) do
			if r.pending then out.pendingPlace = true end
			if r.e then
				out.hasThing = true
				if r.e.npc then out.hasNpc = true end
			elseif r.src and (r.src:find("^npc:") or r.src:find("^object:")) then
				out.hasThing = true
				if r.src:find("^npc:") then out.hasNpc = true end
				if deferred then out.deferredClaim = true end
			end
		end
	end
	return out
end

-- The evidence pack's facts of item id (WowCompanion_Items' Availability; its reader drops each
-- fact's typed key, so a fact's kind is told here by its words, tools/item_availability.py's):
-- { loaded (the pack is), batch (its stamp), lines (each fact's words), seen (a copy was: any
-- observed fact), ah (the newest day a listing was read), vendors (NPC IDs the player saw selling
-- it), quests ({ [quest] = the day it was offered | true: only listed }), recipes (spells the client
-- lists), looted, made (the newest day of each), used }
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
-- "2026-12-04" as "4 Dec"; nil for other words
function M.dayOf(s)
	local _, m, d = tostring(s or ""):match("(%d+)-(%d+)-(%d+)")
	if not m then return nil end
	return ("%d %s"):format(tonumber(d), MONTHS[tonumber(m)] or m)
end
local function newer(a, b)
	if b and (not a or a == true or b > a) then return b end
	return a or true
end
local factsMemo = {}
function M.itemFacts(id)
	local evidence, batch = Src.ItemAvailability(id)
	local f = factsMemo[id]
	if f and f.evidence == evidence and f.batch == batch then return f end
	f = { evidence = evidence, loaded = batch ~= nil, batch = batch, lines = {}, seen = false, vendors = {}, quests = {}, recipes = {} }
	for line in (evidence or ""):gmatch("[^\t]+") do
		f.lines[#f.lines + 1] = line
		local d = line:match("(%d+%-%d+%-%d+)$")
		local listed = line:match("^Listed in quest (%d+) reward data")
		local given, gd = line:match("^Reward offered by quest (%d+) (%S+)")
		local npc = line:match("^Listed by vendor (%d+)")
		local spells = line:match("^Recipe in client data: ([%d, ]+)")
		if listed then
			listed = tonumber(listed)
			if f.quests[listed] == nil then f.quests[listed] = true end
		elseif given then
			f.seen, f.quests[tonumber(given)] = true, gd
		elseif spells then
			for s in spells:gmatch("%d+") do f.recipes[#f.recipes + 1] = tonumber(s) end
		else
			f.seen = true
			if line:find("^Auction listing") then f.ah = newer(f.ah, d)
			elseif npc then f.vendors[#f.vendors + 1] = tonumber(npc)
			elseif line:find("^Recorded in loot %d") then f.looted = newer(f.looted, d)
			elseif line:find("^Crafted") then f.made = newer(f.made, d)
			elseif line:find("^Used by a player") then f.used = true end
		end
	end
	factsMemo[id] = f
	return f
end

-- the zone a thing behind a row was last seen in, for a row that names a seller ("Gorhak, Desolace"):
-- the book's entry, else other players' records of where it stood
function M.srcPlace(src, row)
	local e = row and row.e or FX.entryOf(src)
	if e then
		local at, words = M.lastSeen(e)
		return at and words or nil
	end
	local side, id = src:match("^(%a+):(%d+)$")
	id = tonumber(id)
	local c = side == "npc" and C.Claims.Npc(id) or side == "object" and C.Claims.Object(id) or nil
	local first
	for map in pairs(c and c.points or {}) do if not first or map < first then first = map end end
	return first and zoneName(first) or nil
end
-- the names of the first few things, "A, B…" (plain text: captions read in Style.CAPTION)
local function names(list, n)
	local out = {}
	for i = 1, math.min(n, #list) do out[i] = (list[i].name or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") end
	return table.concat(out, ", ") .. (#list > n and "…" or "")
end
-- an NPC's name: the book's, the game's, other players'
local function npcName(npc)
	local e = FX.entryOf("npc:" .. npc)
	local c = C.Claims.Npc(npc)
	return (e and nameOf(e)) or (C.NpcNamed(npc) and C.NpcName(npc)) or (c and c.name) or nil
end
-- Get it's ways after buying, selling and making, in its order (most direct first): the row's words
-- for the way (things named at its right), or for one thing and for many; the level's name
M.GET = {
	{ way = "mine", one = "Mine it", list = "Mined from" },
	{ way = "herb", one = "Gather it", list = "Gathered from" },
	{ way = "skin", one = "Skin it", list = "Skinned from" },
	{ way = "fish", one = "Fish it", list = "Fished in" },
	{ way = "pick", one = "Pick pockets", list = "Pickpocketed from" },
	{ way = "drop", single = "Drops from %s", many = "Drops from %d creatures", list = "Dropped by" },
	{ way = "roll", single = "Rolled in %s", many = "Rolled in %d encounters", list = "Rolled in" },
	{ way = "open", single = "Found in %s", many = "Found in %d objects", list = "Found in" },
	{ way = "inside", one = "Inside", list = "Inside" },
}
M.GET_KEY = { sell = "getsell", mine = "getmine", herb = "getherb", skin = "getskin", fish = "getfish", pick = "getpick",
	drop = "getdrop", roll = "getroll", open = "getopen", inside = "getin" }
M.GET_SIDE, M.GET_LIST = {}, { sell = "Sold by" }
for way, side in pairs(M.GET_KEY) do M.GET_SIDE[side] = way end
for _, g in ipairs(M.GET) do M.GET_LIST[g.way] = g.list end
-- each way's things (its rows' src, once each, most given first): { [way] = { { src, name, row, n } } }
function M.waySources(waySections)
	local by, at = {}, {}
	for _, s in ipairs(waySections) do
		if s.way and s.way ~= "how" then
			by[s.way], at[s.way] = by[s.way] or {}, at[s.way] or {}
			for _, r in ipairs(s.rows) do
				local src = r.src or r.key
				local t = at[s.way][src]
				if not t then
					t = { src = src, name = r.name, row = r, n = 0, order = #by[s.way] }
					at[s.way][src], by[s.way][#by[s.way] + 1] = t, t
				elseif (r.go and not t.row.go) or (r.cost and not t.row.cost) then
					t.row, t.name = r, r.name
				end
				t.n = math.max(t.n, r.n or 0)
			end
		end
	end
	for _, list in pairs(by) do
		table.sort(list, function(a, b) return a.n > b.n or (a.n == b.n and a.order < b.order) end)
	end
	return by
end
-- the recipes that make item id, each as Get it says it: { spell, line (its profession's words),
-- known ("you" / "another": a character of the player's knows it), teachers (trainers' NPC IDs),
-- pattern (an item teaching it), witness (someone was seen with it) }
function M.makeWays(id)
	local out = {}
	for _, spell in ipairs(C.RecipesMaking[id] or {}) do
		local a = M.recipeAnswer(spell)
		local mine, other = false, false
		for who, known in pairs(bs.book.recipes or {}) do
			if known[spell] then if who == me() then mine = true else other = true end end
		end
		local teachers = {}
		for npc in pairs(a.listedBy) do teachers[#teachers + 1] = npc end
		table.sort(teachers)
		local pattern
		for _, item in pairs(a.patterns or {}) do pattern = pattern or item end
		out[#out + 1] = { spell = spell, line = R.SkillLineName(C.ProfessionSpells[spell]) or "a profession",
			known = mine and "you" or other and "another" or nil, teachers = teachers, pattern = pattern, witness = a.witness }
	end
	return out
end
local function teacherWords(m)
	return M.learnShort(m.spell)
end
-- whether anyone was seen finishing quest q: this character, or other players' records of where it is
-- handed in (EG Link's enders, recorded from hand-ins)
local function questFinished(q)
	if R.QuestDone(q) then return true end
	local c = C.Claims.Quest(q)
	return c ~= nil and #(c.enders or {}) > 0
end
-- what choosing it means, from the quest's reward choices: "your choice of this or Dry Moss Tunic"
local function choiceWords(q, id)
	local c = C.Claims.Quest(q)
	local others, mine = {}, false
	for _, it in ipairs(c and c.choices or {}) do
		local item = type(it) == "table" and it.item or it
		if item == id then mine = true else others[#others + 1] = item end
	end
	if not mine or #others == 0 then return "" end
	if #others == 1 then return ("your choice of this or %s"):format(itemName(others[1]) or C.Claims.ItemName(others[1]) or "another item") end
	return ("one of %d choices"):format(#others + 1)
end

-- Get it: one row per way, most direct first, each a door to what does it (the shop, the seller's
-- page, the recipe, the quest, the list of creatures); read-only lines at its foot say what is not
-- known, once. The source job and an unavailable evidence pack have distinct states.
M.CHECKING = "Checking what is known…"
M.CHECKING_LOCAL = "Reading your journal"
M.NO_WAY = "No known way to get one."
function M.getItSection(id, waySections)
	local rows, notes = {}, {}
	local sec = { label = "Get it", right = "", rows = rows }
	if not waySections then
		rows[1] = { key = "get:checking", note = M.CHECKING, pending = true }
		return sec
	end
	local localPending = waySections.localPending == true
	local f = M.itemFacts(id)
	local Comp = Src.Companion()
	-- the auction house: the newest scan's listings, else the last read that held one
	local Mk = Src.Market()
	local house = Mk and MK.house()
	local older
	if house then
		local now = MK.latest(house, id)
		if now.cheapest then
			rows[#rows + 1] = { key = "get:ah", name = "Buy at the auction house", right = ("from %s · %d up"):format(money(now.cheapest), now.up),
				atlas = "Auctioneer",
				go = Comp and Comp.CanOpen and Comp.CanOpen("buy", id) and { kind = "link", open = "buy", arg = id, name = "Buy" } or P.chart(id) }
		else
			local last
			for _, r in ipairs(Mk.Series(house, id)) do if (r.low or 0) > 0 and (not last or r.taken > last.taken) then last = r end end
			if last then
				older = { key = "get:ah", name = "Seen at the auction house", right = ("last %s, %s"):format(day(last.taken), money(last.low)),
					atlas = "Auctioneer", go = P.chart(id) }
			end
		end
	end
	if not older and #rows == 0 and f.ah then
		older = { key = "get:ah", name = "Seen at the auction house", right = M.dayOf(f.ah) and ("last " .. M.dayOf(f.ah)) or "",
			atlas = "Auctioneer", go = Mk and P.chart(id) or nil }
	end
	local by = waySections.by or M.waySources(waySections)
	-- sellers: each by name and zone while few, else one door to them all
	local sellers = by.sell or {}
	if #sellers > 0 and #sellers <= 3 then
		for _, t in ipairs(sellers) do
			local place = M.srcPlace(t.src, t.row)
			rows[#rows + 1] = { key = "get:sell:" .. t.src, name = place and ("%s, %s"):format(t.name, place) or t.name,
				right = t.row.cost or "", e = t.row.e, map = t.row.map, placed = t.row.placed, icon = t.row.icon, atlas = t.row.atlas,
				go = t.row.go or P.thing(M.GET_KEY.sell .. ":" .. id) }
		end
		-- two sellers asking different prices (Pattern: Centaur Hoofwarmers, 60 against 15 totems):
		-- which to visit turns on it, and nothing recorded says why
		local costs = {}
		for _, t in ipairs(sellers) do costs[#costs + 1] = t.row.cost or "" end
		local differ = M.pricesDiffer(costs)
		if differ then rows[#rows + 1] = { key = "get:sell:differ", note = differ } end
	elseif #sellers > 3 then
		rows[#rows + 1] = { key = "get:sell", name = ("Sold by %d vendors"):format(#sellers), right = names(sellers, 2),
			atlas = ATLAS.vendor, go = P.thing(M.GET_KEY.sell .. ":" .. id) }
	end
	-- making it: a recipe someone was seen with (cast, known, a trainer's), or one only listed for an
	-- item a copy of was seen; one only listed for an item never seen is said at the foot
	local listedOnly
	local seen = f.seen or #rows > 0 or older ~= nil or next(by) ~= nil
	for _, m in ipairs(M.makeWays(id)) do
		if m.witness or #m.teachers > 0 or m.known or seen then
			rows[#rows + 1] = { key = "get:make:" .. m.spell, name = "Make it: " .. m.line, right = teacherWords(m),
				link = { spell = m.spell }, go = P.thing("recipe:" .. m.spell) }
		else
			listedOnly = listedOnly or m.line
		end
	end
	if not listedOnly and #f.recipes > 0 and not C.RecipesMaking[id] then
		listedOnly = R.SkillLineName(C.ProfessionSpells[f.recipes[1]]) or "profession"
	end
	-- gathering, drops, containers: one thing by name, many a door to their list
	for _, g in ipairs(M.GET) do
		local list = by[g.way]
		if list and #list > 0 then
			local one = #list == 1 and list[1] or nil
			local name, right
			if g.one then
				name, right = g.one, names(list, 2)
			elseif one then
				name, right = g.single:format(one.name), M.srcPlace(one.src, one.row) or ""
			else
				name, right = g.many:format(#list), names(list, 2)
			end
			rows[#rows + 1] = { key = "get:" .. g.way, name = name, right = right,
				go = one and one.row.go or P.thing(M.GET_KEY[g.way] .. ":" .. id),
				icon = one and one.row.icon or nil, atlas = one and one.row.atlas or nil, e = one and one.row.e or nil,
				map = one and one.row.map or nil, placed = one and one.row.placed or nil, zone = one and one.row.zone or nil }
		end
	end
	-- quests: a reward seen given first, then one only listed (its doubt said at the foot)
	local qs = {}
	for q in pairs(f.quests) do qs[#qs + 1] = q end
	table.sort(qs, function(a, b)
		local ga, gb = f.quests[a] ~= true, f.quests[b] ~= true
		if ga ~= gb then return ga end
		return a < b
	end)
	for _, q in ipairs(qs) do
		local title = questName(q)
		local row = { key = "get:quest:" .. q, name = "Reward from " .. title, right = choiceWords(q, id), atlas = ART.quest,
			go = P.thing("quest:" .. q) }
		rows[#rows + 1] = row
		if f.quests[q] == true then
			local of = #qs > 1 and title or "the quest"
			if questFinished(q) then
				notes[#notes + 1] = ("Listed by %s. Players have finished it; this reward has not been seen given."):format(of)
			else
				row.unseen = true
				notes[#notes + 1] = ("Listed by %s. Nobody has been seen finishing it."):format(of)
			end
		end
	end
	local sources = 0
	for _, r in ipairs(rows) do if r.key ~= "get:ah" and not r.note then sources = sources + 1 end end
	if older then rows[#rows + 1] = older end
	-- the foot: what no record answers, once (never claim a definitive negative while local records are pending)
	if #rows == 0 then
		if localPending then
			rows[1] = { key = "get:checking", note = M.CHECKING, pending = true }
			return sec
		end
		if not f.loaded then
			rows[1] = { key = "get:evidence", note = "No source recorded. The item evidence pack is unavailable." }
			return sec
		end
		if f.seen then
			notes[#notes + 1] = "Where it comes from: not known."
		else
			notes[#notes + 1] = M.NO_WAY
			notes[#notes + 1] = listedOnly and ("The game lists a %s recipe; nobody has been seen making it."):format(listedOnly)
				or "The game describes this item, but nobody has been seen with one, and nothing known drops, sells, rewards or makes it."
		end
	elseif sources == 0 and not localPending then
		notes[#notes + 1] = "Where it comes from: not known."
	end
	-- the player's own loot: history, not directions, so a line of its own
	if f.looted and f.looted ~= true then notes[#notes + 1] = ("You looted one on %s."):format(M.dayOf(f.looted)) end
	for i, words in ipairs(notes) do rows[#rows + 1] = { key = "get:note:" .. i, note = words } end
	if localPending then rows[#rows + 1] = { key = "get:local", note = M.CHECKING_LOCAL, pending = true } end
	return sec
end

-- An item's first way to get it, short, for a row in a list or a search (the design's right column:
-- "AH 1g 88s", "Gorhak, Desolace", "drops", "quest reward", "no known source"): its words and
-- whether no source is known (the row then in the unseen slate). Cheap: the newest scan, the
-- evidence pack's facts and other players' item index only, never the journal's every entry.
function M.itemWayShort(id)
	local localReady = FX.localItemsReady()
	local f = M.itemFacts(id)
	local Mk = Src.Market()
	local house = Mk and MK.house()
	if house then
		local now = MK.latest(house, id)
		if now.cheapest then return "AH " .. money(now.cheapest), false end
	end
	local ci = C.Claims.Item(id)
	local npc = (ci and ci.vendors[1]) or f.vendors[1]
	if npc then
		local name, place = npcName(npc), M.srcPlace("npc:" .. npc)
		if name then return place and ("%s, %s"):format(name, place) or name, false end
		return "sold by a vendor", false
	end
	for _, m in ipairs(M.makeWays(id)) do
		if m.witness or #m.teachers > 0 or m.known or f.seen then return m.line, false end
	end
	local kinds = {}
	for _, key in ipairs(ci and ci.loot or {}) do
		local l = C.Claims.Loot(key)
		if l then kinds[M.lootKind(l)] = true end
	end
	if ci and #ci.dropped > 0 then kinds.drop = true end
	if ci and #ci.skinned > 0 then kinds.skin = true end
	if #C.Claims.ItemRolls(id) > 0 then kinds.roll = true end
	for _, w in ipairs({ { "mine", "mined" }, { "herb", "gathered" }, { "skin", "skinned" }, { "fish", "fished" }, { "pick", "pickpocketed" },
		{ "drop", "drops" }, { "roll", "group-loot roll" }, { "open", "found in objects" }, { "inside", "in containers" } }) do
		if kinds[w[1]] then return w[2], false end
	end
	if f.looted then return "drops", false end
	local listed, given = false, false
	for q, v in pairs(f.quests) do
		if v ~= true or questFinished(q) then given = true else listed = true end
	end
	if given then return "quest reward", false end
	if not localReady then return "", false end
	if listed then return "quest reward, quest not seen done", true end
	if f.ah then return "seen at the auction house", false end
	if f.seen then return "source not known", false end
	if not f.loaded then return "", false end
	return "no known source", true
end

-- The recipe page (the design of 2026-12-08, its "Recipe pages", and the player's picks of that day):
-- Learn it first (who teaches it, by name and zone; a pattern and its sellers, by name, zone and price,
-- no dates; what Blizzard said of it, named and dated; "Who teaches it: not known." when nothing
-- answers), then Make it (each material at its cheapest known price, and their total), then Makes (the
-- item, a door). How we know is the last row, a door to the provenance (M.recipeHowSections).

-- whether this character, and another of the player's, knows recipe spell
function knownBy(spell)
	local mine, other = false, false
	for who, known in pairs(bs.book.recipes or {}) do
		if known[spell] then if who == me() then mine = true else other = true end end
	end
	return mine, other
end
-- the trainers known to teach spell (the client's lists of other players' windows, the journal's),
-- one this character has met first: { { npc, met } }
function M.teachersOf(spell)
	local list = {}
	for npc in pairs(M.recipeAnswer(spell).listedBy) do
		local e = FX.entryOf("npc:" .. npc)
		list[#list + 1] = { npc = npc, met = e ~= nil and not e.unseen }
	end
	table.sort(list, function(a, b)
		if a.met ~= b.met then return a.met end
		return a.npc < b.npc
	end)
	return list
end
-- the recipes pattern item teaches (C.RecipePatterns read backwards, once)
local taughtBy
function M.patternRecipes(item)
	if not taughtBy then
		taughtBy = {}
		for spell, items in pairs(C.RecipePatterns or {}) do
			for _, it in ipairs(items) do
				taughtBy[it] = taughtBy[it] or {}
				table.insert(taughtBy[it], spell)
			end
		end
		for _, l in pairs(taughtBy) do table.sort(l) end
	end
	return taughtBy[item]
end
-- the ware of item id in a shop's rows
local function wareIn(rows, id)
	for _, w in ipairs(rows or {}) do if w.item == id then return w end end
end
-- what ware w costs at seller npc: its words (coin and what it costs besides; nil when none was read)
-- and its copper a unit when coin alone buys it. mine: the journal's read of the shop (Book's rows),
-- else other players' (Claims.Vendor's), at this character's standing (unknown: the lowest)
local function wareTerms(npc, w, mine)
	if not w then return nil, nil end
	if mine then
		local words = price(w)
		local coin = #costsOf(w.currencies) == 0 and #costsOf(w.items) == 0 and (w.price or 0) > 0
		return words ~= "" and words or nil, coin and w.price / (w.stack or 1) or nil
	end
	local own = M.standingWith(npc)
	local words = M.wareCost(w, own, true)
	local c = own and (w.cost[own] or 0) > 0 and w.cost[own] or nil
	if not c then
		for st = 4, 8 do
			local x = w.cost[st] or 0
			if x > 0 and (not c or x < c) then c = x end
		end
	end
	return words ~= "" and words or nil, #w.costs == 0 and c and c / (w.stack or 1) or nil
end
-- every seller of item id the records know, each once, the player's own reads first: { npc, src,
-- cost (its price in words), each (copper a unit, coin alone) }; named: with each its row (its page
-- when it has one), name and zone too. Cheap: the evidence pack's sightings and other players' item
-- index, never the journal's every entry (a recipe's preview asks it of each material)
function M.itemSellers(id, named)
	local out, had = {}, {}
	local function add(npc, w, mine)
		if had[npc] then return end
		had[npc] = true
		local cost, each = wareTerms(npc, w, mine)
		local s = { npc = npc, src = "npc:" .. npc, cost = cost, each = each }
		if named then
			s.row = M.claimThingRow({ npc = npc })
			s.name, s.place = s.row.name, M.srcPlace(s.src, s.row)
		end
		out[#out + 1] = s
	end
	for _, e in ipairs(FX.byItem[id] or {}) do
		local w = e.npc and e.vendor and wareIn(e.vendor.rows, id)
		if w then add(e.npc, w, true) end
	end
	local f = M.itemFacts(id)
	for _, npc in ipairs(f.vendors) do
		local e = FX.entryOf("npc:" .. npc)
		local w = e and e.vendor and wareIn(e.vendor.rows, id)
		if w then add(npc, w, true) end
	end
	local ci = C.Claims.Item(id)
	for _, npc in ipairs(ci and ci.vendors or {}) do
		local v = C.Claims.Vendor(npc)
		add(npc, v and wareIn(v.rows, id), false)
	end
	for _, npc in ipairs(f.vendors) do add(npc, nil, false) end
	return out
end
-- the cheapest known price of one of item id: the house's newest scan, or a seller's coin price; and
-- whether the records that would say it (the journal's shops) are still to be read: a price still
-- arriving, never "not known" (the 12-07 loading rule)
function M.cheapestEach(id)
	local best
	local house = Src.Market() and MK.house()
	if house then best = MK.latest(house, id).cheapest end
	for _, s in ipairs(M.itemSellers(id)) do
		if s.each and (not best or s.each < best) then best = s.each end
	end
	return best, not best and not FX.localItemsReady()
end
-- recipe spell's materials' cost: { total (copper of those priced), missing, n, unread (a price
-- still arriving), each ({ [i] = { id, count, each, unread } }) }
local function materialsCost(spell)
	local r = C.Recipes[spell]
	local out = { total = 0, missing = 0, n = 0, unread = false, each = {} }
	for i = 1, #r[3], 2 do
		local id, count = r[3][i], r[3][i + 1]
		local each, unread = M.cheapestEach(id)
		out.n = out.n + 1
		out.each[#out.each + 1] = { id = id, count = count, each = each, unread = unread }
		if each then out.total = out.total + each * count
		else
			out.missing = out.missing + 1
			out.unread = out.unread or unread
		end
	end
	return out
end
-- the materials' total in words: "Materials about 2g 62s", "at least" while a price is missing;
-- checking (its words) while one is still arriving
local function materialsLine(m, checking)
	if m.unread then return checking end
	if m.missing == m.n then return "Materials: prices not known" end
	if m.missing > 0 then
		return "Materials at least " .. money(m.total >= 10000 and math.floor(m.total / 100) * 100 or math.floor(m.total))
	end
	return "Materials about " .. money(m.total >= 10000 and math.floor(m.total / 100 + 0.5) * 100 or m.total)
end
-- sellers' prices in words, one each (""; none read): the design's line when they differ, else nil.
-- Which seller to visit turns on it, and nothing recorded says why (standing, clan, a change)
function M.pricesDiffer(costs)
	local seen, n = {}, 0
	for _, c in ipairs(costs) do
		if c ~= "" and not seen[c] then seen[c], n = true, n + 1 end
	end
	if n < 2 then return nil end
	return #costs == 2 and "Why the two prices differ: not known." or "Why the prices differ: not known."
end
-- what Blizzard said of recipe spell (C.RecipeNotices: its hotfix notes), named and dated: "Blizzard
-- fixed learning from this pattern on 23 Nov."; nil when it said nothing
function M.noticeWords(spell)
	local n = C.RecipeNotices[spell]
	if not n then return nil end
	local d = M.dayOf(n[1]) or n[1]
	local text = n[2]
	if not text then return ("Blizzard's notes of %s name this recipe."):format(d) end
	local fixed = text:match("^Blizzard fixed (.-)%.?$")
	if fixed then return ("Blizzard fixed %s on %s."):format((fixed:gsub("the pattern", "this pattern")), d) end
	local says = text:match("^Blizzard says (.-)%.?$")
	if says then return ("Blizzard said on %s that %s."):format(d, says) end
	return ("%s (Blizzard, %s)"):format(text, d)
end
-- A recipe's first way to learn it, short, for a row in a list, a search or an item's Make it (the
-- design's right column): "you know this", a trainer's name, "pattern, Gorhak", "teacher not known".
-- Never the witness phrases: those are How we know's
function M.learnShort(spell)
	local mine, other = knownBy(spell)
	if mine then return "you know this" end
	local t = M.teachersOf(spell)
	if #t > 0 then
		local name = npcName(t[1].npc)
		if not name then return plural(#t, "trainer", "trainers") end
		return #t > 1 and ("%s and %d more"):format(name, #t - 1) or name
	end
	local patterns = C.RecipePatterns[spell]
	for _, item in ipairs(patterns or {}) do
		local s = M.itemSellers(item)[1]
		if s then return "pattern, " .. (npcName(s.npc) or "a vendor") end
	end
	if patterns then return "pattern, seller not known" end
	if other then return "another of yours knows this" end
	return "teacher not known"
end
-- a trainer of spell as a Learn it row: its name and zone, the lesson's price others recorded
local function teacherRow(spell, npc)
	local base = M.claimThingRow({ npc = npc })
	local place = M.srcPlace("npc:" .. npc, base)
	local lessons, cost = C.Claims.Trainer(npc), nil
	for _, w in ipairs(lessons and lessons.rows or {}) do
		if w.spell == spell then cost = M.priceAt(w.cost, M.standingWith(npc)) break end
	end
	return { key = "learn:npc:" .. npc, name = place and ("%s, %s"):format(base.name, place) or base.name, right = cost or "",
		e = base.e, map = base.map, placed = base.placed, icon = base.e and base.icon or nil, atlas = base.e and base.atlas or ATLAS.trainer,
		go = base.go, dim = base.dim, unseen = base.unseen }
end
M.LEARN_NONE = "Who teaches it: not known."
function M.learnItSection(spell)
	local rows = {}
	local sec = { label = "Learn it", right = "", rows = rows }
	-- the journal read and its own vendors indexed: the trainers and sellers others recorded are read
	-- from their packs directly, never waiting on every claim being filed (26 s, round 21)
	if not (C.Ready() and FX.localItemsReady()) then
		rows[1] = { key = "learn:checking", note = M.CHECKING, pending = true }
		return sec
	end
	local mine, other = knownBy(spell)
	if mine then rows[#rows + 1] = { key = "learn:you", note = "You know this." }
	elseif other then rows[#rows + 1] = { key = "learn:another", note = "Another of your characters knows this." } end
	-- trainers: each by name and zone while few, else one door to them all
	local teachers = M.teachersOf(spell)
	if #teachers <= 3 then
		for _, t in ipairs(teachers) do rows[#rows + 1] = teacherRow(spell, t.npc) end
	else
		local few = {}
		for i = 1, 3 do few[i] = { name = npcName(teachers[i].npc) or "a trainer" } end
		rows[#rows + 1] = { key = "learn:trainers", name = ("Taught by %d trainers"):format(#teachers), right = names(few, 2),
			atlas = ATLAS.trainer, go = P.thing("teachers:" .. spell) }
	end
	-- a pattern: a door to it, then its sellers by name, zone and price (a door to them all when many)
	local patterns = C.RecipePatterns[spell]
	for _, item in ipairs(patterns or {}) do
		local sellers = M.itemSellers(item, true)
		rows[#rows + 1] = itemRow(item, #sellers == 0 and "seller not known" or "", { key = "learn:pattern:" .. item })
		if #sellers <= 3 then
			local costs = {}
			for _, s in ipairs(sellers) do
				rows[#rows + 1] = { key = "learn:sell:" .. item .. ":" .. s.npc, name = s.place and ("%s, %s"):format(s.name, s.place) or s.name,
					right = s.cost or "", e = s.row.e, map = s.row.map, placed = s.row.placed, icon = s.row.e and s.row.icon or nil,
					atlas = s.row.e and s.row.atlas or ATLAS.vendor, go = s.row.go or P.thing(M.GET_KEY.sell .. ":" .. item),
					dim = s.row.dim, unseen = s.row.unseen }
				costs[#costs + 1] = s.cost or ""
			end
			local differ = M.pricesDiffer(costs)
			if differ then rows[#rows + 1] = { key = "learn:differ:" .. item, note = differ } end
		else
			rows[#rows + 1] = { key = "learn:sellers:" .. item, name = ("Sold by %d vendors"):format(#sellers), right = names(sellers, 2),
				atlas = ATLAS.vendor, go = P.thing(M.GET_KEY.sell .. ":" .. item) }
		end
	end
	if #teachers == 0 and not patterns and not mine then
		rows[#rows + 1] = { key = "learn:none", note = M.LEARN_NONE }
		rows[#rows + 1] = { key = "learn:none:why", note = "No trainer has been seen offering it, and the game lists no pattern for it." }
	end
	local said = M.noticeWords(spell)
	if said then rows[#rows + 1] = { key = "learn:notice", note = said } end
	return sec
end
-- Make it: each material, its count and its cheapest known price ("price not known" where none is;
-- "no known way to get it" where nothing answers how), and the total ("about", or "at least" while a
-- price is missing). nil for a recipe that takes nothing
function M.makeItSection(spell)
	local m = materialsCost(spell)
	if m.n == 0 then return nil end
	local rows = {}
	for _, x in ipairs(m.each) do
		local right, none
		if x.each then
			right = ("x%g   %s each"):format(x.count, money(x.each))
		elseif x.unread then
			right = ("x%g   checking prices…"):format(x.count)
		else
			local _, slate = M.itemWayShort(x.id)
			none = slate
			right = ("x%g   %s"):format(x.count, none and "no known way to get it" or "price not known")
		end
		rows[#rows + 1] = itemRow(x.id, right, none and { unseen = true } or nil)
	end
	rows[#rows + 1] = { key = "make:total", note = materialsLine(m, "Materials: checking prices…") }
	return { label = "Make it", right = "", rows = rows }
end
-- Makes: the item, a door to its page, and the first way to have one otherwise (the house's listings)
function M.makesSection(spell)
	local id, count = C.Recipes[spell][2][1], C.Recipes[spell][2][2]
	if not id then return nil end
	local right
	local house = Src.Market() and MK.house()
	local now = house and MK.latest(house, id)
	if now and now.cheapest then right = ("%d at the house from %s"):format(now.up, money(now.cheapest))
	else
		-- another way to have one; this very recipe's profession is not news on its page
		right = (M.itemWayShort(id))
		if right == R.SkillLineName(C.ProfessionSpells[spell]) then right = "" end
	end
	if (count or 1) > 1 then right = join({ ("x%g"):format(count), right }, "   ") end
	return { label = "Makes", right = "", rows = { itemRow(id, right) } }
end
-- the recipe's run and skill, "Armor Kits · skill 225" (the preview's and the record's head)
function M.skillWords(spell)
	local n = M.recipeSkill(spell)
	return n and tostring(n) or "?"
end
M.NOBODY = "Nobody has been seen making or teaching it."
-- the record's head (the preview's, so the page opened from a hover looks like what was just seen):
-- its run as the label, the skill at its right, the recipe by its picture and name, and for a
-- catalog-only recipe the presence sentence
function M.recipeHead(spell)
	local _, group = M.recipeGroupOf(spell)
	local rows = { { key = "head:recipe", kind = "fact", name = C.Recipes[spell][1], right = "", icon = M.recipeIcon(spell), link = { spell = spell } } }
	if not M.recipeWitness(spell) then rows[2] = { key = "head:nobody", note = M.NOBODY } end
	return { label = group[1], right = "skill " .. M.skillWords(spell), head = true, rows = rows }
end
-- what an item is, short: "Leather hands · level 47 · binds when equipped"; nil while the game has
-- not said (and the words when it has no such item)
local BINDS = { "binds when picked up", "binds when equipped", "binds when used" }
local function itemEssentials(id)
	local b = R.ItemBasics(id)
	if not b.known then return "an item this game's data does not name" end
	local what = b.sub or b.type
	if what and b.slot then what = ("%s %s"):format(what, b.slot:lower()) end
	local out = {}
	if what then out[1] = what:sub(1, 1):upper() .. what:sub(2) end
	if b.level and b.level > 1 then out[#out + 1] = ("level %d"):format(b.level) end
	if BINDS[b.bind or 0] then out[#out + 1] = BINDS[b.bind] end
	return table.concat(out, " · ")
end
-- The preview of recipe spell (the design's 2, "Preview"), as a table to lay in columns: its head
-- (picture, name, "<run> · skill N"), the presence sentence for a catalog-only recipe, its facts in
-- order of importance (each { label (the first of its kind only), text, cost (words, at the right),
-- quiet (a second line's caption) }: Makes, then Learn), then its materials, each { icon, name,
-- count, cost (copper for all of them: nil while not known), checking (a price still arriving),
-- unseen (no known way to get it) }, and their total { copper, least (a price missing), checking }
-- (nil when no price is known). { icon, name, sub, presence, facts, materials, total }
function M.recipePeek(spell)
	local r = C.Recipes[spell]
	local _, group = M.recipeGroupOf(spell)
	local out = { icon = M.recipeIcon(spell), name = r[1], sub = ("%s · skill %s"):format(group[1], M.skillWords(spell)),
		facts = {}, materials = {} }
	if not M.recipeWitness(spell) then out.presence = M.NOBODY end
	local facts, label = out.facts, nil
	local function fact(kind, text, cost, quiet)
		facts[#facts + 1] = { label = kind ~= label and kind or nil, text = text, cost = cost, quiet = quiet }
		label = kind
	end
	-- Makes: the item if its name is not the recipe's, its essentials and how many under it; an
	-- enchant's effect
	local made, count = r[2][1], r[2][2]
	if made then
		local name = R.ItemName(made) or C.Claims.ItemName(made)
		local what = itemEssentials(made)
		if (count or 1) > 1 then what = join({ ("x%g"):format(count), what }, " · ") end
		if name and name ~= r[1] then
			fact("Makes", name)
			if what ~= "" then fact("Makes", what, nil, true) end
		elseif what ~= "" then
			fact("Makes", what)
		end
	else
		fact("Makes", R.SpellDescription(spell))
	end
	-- Learn: "You know this" first (an alt may still want the source), then the first way, its place,
	-- its cost at the right
	if not M.known() then fact("Learn", M.CHECKING)
	else
		local mine, other = knownBy(spell)
		if mine then fact("Learn", "You know this") end
		local teachers = M.teachersOf(spell)
		local patterns = C.RecipePatterns[spell]
		if #teachers > 0 then
			local t = teacherRow(spell, teachers[1].npc)
			fact("Learn", t.name, t.right ~= "" and t.right or nil)
			if #teachers > 1 then fact("Learn", ("and %s"):format(plural(#teachers - 1, "more trainer", "more trainers")), nil, true) end
		elseif patterns then
			local item = patterns[1]
			fact("Learn", itemName(item) or C.Claims.ItemName(item) or "A pattern")
			local s = M.itemSellers(item, true)[1]
			if s then fact("Learn", s.place and ("%s, %s"):format(s.name, s.place) or s.name, s.cost, true)
			else fact("Learn", "seller not known", nil, true) end
		elseif not mine then
			fact("Learn", other and "Another of your characters knows this" or M.LEARN_NONE)
		end
	end
	-- the materials, count as Blizzard's reagent slots give it, and what all of each costs now
	local m = materialsCost(spell)
	for _, x in ipairs(m.each) do
		local row = itemRow(x.id)
		local unseen = not x.each and not x.unread and select(2, M.itemWayShort(x.id)) or nil
		out.materials[#out.materials + 1] = { icon = row.icon, name = row.name, count = x.count,
			cost = x.each and x.each * x.count or nil, checking = x.unread, unseen = unseen and true or nil }
	end
	if m.n > 0 and (m.unread or m.missing < m.n) then
		out.total = { copper = m.total, least = m.missing > 0, checking = m.unread }
	end
	return out
end
function M.recipeSections(spell)
	local out = { M.recipeHead(spell), M.learnItSection(spell) }
	out[#out + 1] = M.makeItSection(spell)
	out[#out + 1] = M.makesSection(spell)
	out[#out + 1] = { label = "How we know", right = "", how = true, rows = { { key = "how", kind = "door", name = "Who was seen making, knowing or teaching it",
		right = "", icon = NOTE_ICON, go = P.thing("learnhow:" .. spell) } } }
	return out
end
-- the trainers of spell, every one (Learn it's door when there are many)
function M.teacherSections(spell)
	local rows = {}
	for _, t in ipairs(M.teachersOf(spell)) do rows[#rows + 1] = teacherRow(spell, t.npc) end
	return { { label = "Taught by", right = tostring(#rows), rows = rows } }
end
-- a pattern item's page: the recipes it teaches, and what Blizzard said of learning them
function M.teachesSection(id)
	local spells = M.patternRecipes(id)
	if not spells then return nil end
	local rows = {}
	for _, spell in ipairs(spells) do
		if C.Recipes[spell] then rows[#rows + 1] = M.recipeRow(spell, R.SkillLineName(C.ProfessionSpells[spell]) or "") end
	end
	for _, spell in ipairs(spells) do
		local said = M.noticeWords(spell)
		if said then rows[#rows + 1] = { key = "teach:notice:" .. spell, note = said } end
	end
	if #rows == 0 then return nil end
	return { label = "Teaches", right = "", rows = rows }
end
-- the witness phrases (tools/make_profession_spells.py's) as plain sentences, and where each came from
local WITNESS = {
	["Cast by a player"] = "Someone was seen making it: a cast in your combat log, or your own crafting.",
	["Known by a player"] = "One of your characters knows it.",
	["Trainer offered"] = "A trainer was seen offering it: on your visit, or in other players' records (EG Link).",
}
-- How we know a recipe: who was seen making, knowing or teaching it, what the game's own data says
-- (its trainers, its pattern), what Blizzard said and where; the credits last
function M.recipeHowSections(spell)
	local rows, phrases, have = {}, {}, {}
	local function add(p)
		if p ~= "" and not have[p] then have[p], phrases[#phrases + 1] = true, p end
	end
	for p in (C.Recipes[spell][4] or ""):gmatch("[^;]+") do add((p:gsub("^%s+", ""):gsub("%s+$", ""))) end
	if bs.book.crafts and bs.book.crafts[spell] then add("Cast by a player") end
	local mine, other = knownBy(spell)
	if mine or other then add("Known by a player") end
	if bs.book.trainerSpells and bs.book.trainerSpells[spell] then add("Trainer offered") end
	for i, p in ipairs(phrases) do rows[#rows + 1] = { key = "rhow:" .. i, note = WITNESS[p] or (p .. ".") } end
	if #phrases == 0 then
		rows[#rows + 1] = { key = "rhow:none", note = "Nobody has been seen making it, knowing it or offering it; only the game's own recipe data lists it." }
	end
	local t = M.teachersOf(spell)
	if #t > 0 then
		rows[#rows + 1] = { key = "rhow:trainers", note = ("%s listed as teaching it, from trainers' windows you or other players opened."):format(plural(#t, "trainer is", "trainers are")) }
	end
	for _, item in ipairs(C.RecipePatterns[spell] or {}) do
		rows[#rows + 1] = { key = "rhow:pattern:" .. item, note = ("The game's own data names %s as teaching it."):format(itemName(item) or C.Claims.ItemName(item) or "a pattern the game has not sent yet") }
	end
	local said = M.noticeWords(spell)
	if said then
		rows[#rows + 1] = { key = "rhow:notice", note = said }
		rows[#rows + 1] = { key = "rhow:notice:link", note = "Blizzard's notes: " .. tostring(C.RecipeNoticeSource) }
	end
	return { { label = "Records", right = "", rows = rows },
		{ label = "Credits", right = "", rows = { { key = "rhow:credits", kind = "door", name = "Credits", right = "", go = P.thing("credits:1"), icon = NOTE_ICON } } } }
end

-- How we know: the item page's last section, a door to its facts' sources (the level M.howSections)
function M.howDoorSection(id)
	local f = M.itemFacts(id)
	local from, have = {}, {}
	local function add(words) if not have[words] then have[words], from[#from + 1] = true, words end end
	for _, line in ipairs(f.lines) do
		if line:find("EG Link") then add("other players' records")
		elseif line:find("^Auction listing") then add("the auction house")
		elseif line:find("^Listed in quest") or line:find("^Recipe in client data") then add("the game's own data")
		else add("your play") end
	end
	local ci = C.Claims.Item(id)
	if ci and (#ci.dropped > 0 or #ci.skinned > 0) then add("Drop Tables' counts") end
	local words = "Where these facts come from"
	if #from == 1 then words = "From " .. from[1]
	elseif #from > 1 then words = ("From %s and %s"):format(table.concat(from, ", ", 1, #from - 1), from[#from]) end
	return { label = "How we know", right = "", rows = { { key = "how", kind = "door", name = words, right = "", icon = NOTE_ICON, go = P.thing("known:" .. id) } } }
end
-- one evidence fact as a plain sentence: names for IDs, a day for a date, the source in brackets,
-- plainly (no build or file talk on a page: the player, 2026-12-11)
local function factSentence(line, id)
	local d = M.dayOf(line:match("(%d+%-%d+%-%d+)$")) or "date not known"
	local function eg(words) return ("%s (EG Link)."):format(words) end
	if line:find("^Auction listing") then return ("Listed at the auction house, %s."):format(d) end
	if line:find("^Recorded in loot %(EG Link") then return eg("Other players looted it") end
	if line:find("^Listed by a vendor %(EG Link") then
		local ci, who = C.Claims.Item(id), {}
		for i, npc in ipairs(ci and ci.vendors or {}) do
			if i > 3 then who[#who + 1] = "others" break end
			who[#who + 1] = npcName(npc) or "a vendor"
		end
		return eg(("Other players saw %s selling it"):format(#who > 0 and table.concat(who, ", ") or "a vendor"))
	end
	if line:find("^Used by a player") then return eg("Other players used one") end
	local npc = line:match("^Listed by vendor (%d+)")
	if npc then return ("You saw %s selling it, %s."):format(npcName(tonumber(npc)) or "a vendor", d) end
	if line:find("^Recorded in loot %d") then return ("You looted one, %s."):format(d) end
	if line:find("^Loot variant seen") then return ("You looted a variant of it, %s."):format(d) end
	if line:find("^Crafted") then return ("You made one, %s."):format(d) end
	local q = line:match("^Reward offered by quest (%d+)")
	if q then return ("You were offered it as the reward of %s, %s."):format(questName(tonumber(q)), d) end
	q = line:match("^Listed in quest (%d+) reward data")
	if q then return ("The game lists it as a reward of %s; nobody has been seen given it."):format(questName(tonumber(q))) end
	local spells = line:match("^Recipe in client data: ([%d, ]+)")
	if spells then
		local named = {}
		for s in spells:gmatch("%d+") do
			local r = C.Recipes[tonumber(s)]
			named[#named + 1] = r and r[1] or ("recipe " .. s)
		end
		return ("The game lists a recipe that makes it: %s."):format(table.concat(named, ", "))
	end
	return line
end
M.factSentence = factSentence
-- the How we know level of item id: each fact a plain sentence, when the facts were gathered, then
-- other players' sources (named plainly: who and how many players) and the credits
function M.howSections(id)
	local made = M.itemWays(id)
	local localPending = not made or made.localPending == true
	local out = {}
	local f = M.itemFacts(id)
	local rows = {}
	for i, line in ipairs(f.lines) do rows[#rows + 1] = { key = "how:" .. i, note = factSentence(line, id) } end
	if not f.loaded then
		rows[#rows + 1] = { key = "how:none", note = "The evidence pack is not loaded." }
	elseif #f.lines == 0 and not localPending then
		rows[#rows + 1] = { key = "how:none", note = "No record of this item: no sighting, no listing, no loot." }
	end
	local when = tostring(f.batch or ""):match("^%S+ / (%d+%-%d+%-%d+)")
	if when then
		local at = tostring(f.batch):match("(%d+:%d+)$")
		rows[#rows + 1] = { key = "how:batch", note = ("These facts were gathered on %s%s."):format(M.dayOf(when), at and (" at " .. at) or "") }
	end
	if not made then
		rows[#rows + 1] = { key = "how:checking", note = M.CHECKING, pending = true }
	elseif made.localPending then
		rows[#rows + 1] = { key = "how:local", note = M.CHECKING_LOCAL, pending = true }
	end
	out[1] = { label = "Records", right = "", rows = rows }
	if not made then return out end
	local credits = false
	for _, s in ipairs(made) do
		if s.way == "how" then
			out[#out + 1] = s
			credits = true
		end
	end
	if not credits then
		out[#out + 1] = { label = "Credits", right = "", rows = { { key = "how:credits", kind = "door", name = "Credits", right = "", go = P.thing("credits:1"), icon = NOTE_ICON } } }
	end
	return out
end
-- a level of one way of item id (M.GET_KEY's): every section of that way; nil while its ways are made
function M.waySections(id, way)
	local made = M.itemWays(id)
	if not made then return nil end
	local out = {}
	for _, s in ipairs(made) do
		if s.way == way then out[#out + 1] = s end
	end
	if made.localPending then
		if #out == 0 then return nil end
		out[#out + 1] = { label = "Your journal", right = "", rows = { { key = "way:local", note = M.CHECKING_LOCAL, pending = true } } }
	end
	return out
end

-- An NPC's or an object's page (the design of 2026-12-08, player/research/presence-user-first-2026-12-08.md,
-- and its review's NPC rows, presence-ux-review-2026-12-08.md section 1): whom to visit, where, for
-- what, and what can be had from it. Where it is first (its zones, each a door; the preview's map as
-- before), then what it is for: Sells, Teaches, Services, Flies to, Quests, then what it drops (by
-- name while few, else one door row to the list a level down; no rates). The player's records and
-- other players' are one list each, never told apart by a label: a ware other players saw that the
-- player's own last whole look at the shop did not show goes last, in the unseen slate, "Not on sale
-- when you looked". What it is (its levels, its type, the press that targets it), what went wrong
-- there and its fights follow, then what a visit would answer, and How we know last: a door to where
-- each fact came from, with its dates and whose records, plainly (M.thingHowSections)
function M.sections(e)
	local out = {}
	local function section(label, right, rows, cols, kind) if #rows > 0 then out[#out + 1] = { label = label, right = right or "", rows = rows, cols = cols, kind = kind } end end
	section("Where", nil, M.whereRows(e))
	local target = e.npc and M.targetMacro(e.npc)
	if target then
		section("Actions", nil, { { key = "target", kind = "command", name = "Target and mark", icon = [[Interface\TargetingFrame\UI-RaidTargetingIcon_8]], secure = target } })
	end
	local rows, cols, n = M.sellRows(e)
	section("Sells", n and tostring(n) or nil, rows)
	rows, cols, n = M.teachRows(e)
	section("Teaches", n and tostring(n) or nil, rows, cols)
	section("Services", nil, M.serviceRows(e), nil, "facts")
	local flies, flyCols, other = M.flightRows(e)
	if #flies == 0 then flies, flyCols, other = M.claimFlightRows(e), nil, false end
	section("Flies to" .. (other and M.ANOTHER or ""), tostring(#flies), flies, flyCols)
	section("Quests", nil, M.questRowsOf(e))
	local loot = M.lootSection(e)
	if loot then out[#out + 1] = loot end
	-- what it is: read-only facts from our read, and theirs where ours says nothing
	rows = e.npc and M.creatureRows(e) or {}
	for _, r in ipairs(M.claimCreatureRows(e)) do rows[#rows + 1] = r end
	section("Creature", nil, rows, nil, "facts")
	-- the game's errors at it (Harvest's balk lines, IDs and numbers only): each the game's own text of
	-- the error, its blank the number it carried and a blank it carried nothing for shown as "…"; how
	-- many times
	if e.balks then
		rows = {}
		for err, f in pairs(e.balks) do
			local words = R.GameText(err)
			words = words and words:gsub("%%[sd]", f.need and tostring(f.need) or "…")
			rows[#rows + 1] = { key = "balk:" .. err, kind = "fact", name = words or "…", right = "", cols = { tostring(f.n) } }
		end
		table.sort(rows, function(a, b) return a.key < b.key end)
		section("Errors here", nil, rows, { "Times" }, "facts")
	end
	-- the boss encounters it was in (Harvest's encounter lines): each one's fights, those won, its
	-- difficulties by the game's names and the group's size last
	-- (each by the client's name of the encounter, Encounters.lua; a difficulty the game does not name, none)
	for id, f in pairs(e.encounters or {}) do
		rows = { { key = "enc:fought", kind = "fact", name = "Fought", right = tostring(f.n) }, { key = "enc:won", kind = "fact", name = "Won", right = tostring(f.won) } }
		local ds = {}
		for d, k in pairs(f.difficulty) do
			local name = R.DifficultyName(d)
			if name then ds[#ds + 1] = name .. (k > 1 and (" x%d"):format(k) or "") end
		end
		table.sort(ds)
		if #ds > 0 then rows[#rows + 1] = { key = "enc:difficulty", kind = "fact", name = "Difficulty", right = table.concat(ds, ", ") } end
		if f.size then rows[#rows + 1] = { key = "enc:size", kind = "fact", name = "Group", right = tostring(f.size) } end
		section(M.encounterName(id), nil, rows, nil, "facts")
	end
	if e.npc then
		local encRows = {}
		for _, eid in ipairs(C.Claims.BossEncounters(e.npc)) do
			local enc = C.Claims.Encounter(eid)
			if enc then
				local inst = enc.map and C.Claims.Instance(enc.map)
				local ename = M.encounterName(eid)
				local right = join({ inst and inst.name or nil, ("%d/%d kills"):format(enc.kills, enc.pulls) }, "  ")
				encRows[#encRows + 1] = { key = "cenc:" .. eid, name = ename, right = right, atlas = ATLAS.creature,
					go = P.thing("encounter:" .. eid) }
			end
		end
		section("Boss encounters" .. M.EG, nil, encRows)
		local cp = C.Claims.CreaturePay(e.npc)
		if cp then
			local repRows = {}
			for i, r in ipairs(cp.rep) do
				local fname = R.FactionName(r.faction) or ("Faction " .. r.faction)
				local sign = r.change >= 0 and "+" or ""
				local cond = join({ r.race, r.diplomat and ("Diplomat " .. r.diplomat) or nil, plural(r.count, "kill", "kills") }, ", ")
				repRows[#repRows + 1] = { key = "crep:" .. i .. ":" .. r.faction, name = fname,
					right = ("%s%d rep  %s"):format(sign, r.change, cond), atlas = "poi-town",
					go = P.thing("faction:" .. r.faction) }
			end
			section("Reputation on kill" .. M.EG, nil, repRows)
			local xpRows = {}
			for i, x in ipairs(cp.xp) do
				xpRows[#xpRows + 1] = { key = "cxp:" .. i, kind = "fact",
					name = ("Level %d vs level %d"):format(x.charLevel, x.mobLevel),
					right = ("%d XP (%s)"):format(x.xp, plural(x.count, "kill", "kills")) }
			end
			section("XP on kill" .. M.EG, nil, xpRows, nil, "facts")
		end
	end
	rows = {}
	for _, g in ipairs(gapsOf(e)) do rows[#rows + 1] = { key = "gap:" .. g.words, kind = "fact", name = g.words, right = "", aimHere = true } end
	local looted = e.npc and select(4, M.killWorth(e.npc))
	if looted and looted > 0 then
		rows[#rows + 1] = { key = "gap:rare", kind = "fact", name = ("Unseen under %s"):format(pct(unseenUnder(looted))), right = plural(looted, "corpse", "corpses"), aimHere = true }
	end
	section("To fill in", nil, rows, nil, "facts")
	out[#out + 1] = M.thingHowDoor(e)
	return out
end

-- the level keys of a thing's page: its drops' list and its How we know ("npcloot:12", "objectknown:3")
local function levelKey(e, what) return (e.npc and "npc" or "object") .. what .. ":" .. (e.npc or e.object) end
M.LEVEL_SIDE = { npcloot = "loot", objectloot = "loot", npcknown = "known", objectknown = "known" }
-- the key of the thing a level is of ("npcloot", 12 -> "npc:12")
function M.levelOwner(side, id) return (side:gsub("loot$", ""):gsub("known$", "")) .. ":" .. id end

-- Where: the zones it stands in (the player's records; other players' for one only they saw), the
-- newest first, each a door to that zone's list. No dates: when it was last seen there is How we know's
function M.whereRows(e)
	local rows, zs = {}, {}
	for m, t in pairs(e.maps) do if not isWide(m) then zs[#zs + 1] = { m = m, t = t } end end
	table.sort(zs, function(a, b) return a.t > b.t or (a.t == b.t and a.m < b.m) end)
	for _, z in ipairs(zs) do
		rows[#rows + 1] = { key = "zone:" .. z.m, name = zoneName(z.m), right = "", go = P.list("zone", z.m, zoneName(z.m)), atlas = "poi-town", map = z.m }
	end
	return rows
end

-- Sells: the wares of the player's own read of its shop (each its price, stock, a holiday it alone was
-- seen on sale in, whether it could be bought then, whether it starts a quest), then other players'
-- wares that read lacks: with no whole read of the player's, as theirs (their price at this character's
-- standing, their stock); after a whole read of the player's, last and in the unseen slate, "Not on
-- sale when you looked". What went unread is said at the foot. Returns the rows, nil, and how many
-- wares; nothing when neither read it
function M.sellRows(e)
	local mine = e.vendor
	local v = e.npc and C.Claims.Vendor(e.npc)
	if not (mine or v) then return {}, nil, nil end
	local rows, ours, n = {}, {}, 0
	if mine then
		-- a ware only ever seen on sale during a holiday says so (the vendor's own times aside)
		local facts, holiday = C.Facts(), e.npc and T.When(C.Facts(), "npc:" .. e.npc)
		for _, w in ipairs(mine.rows) do
			local stock = (w.stock and w.stock >= 0) and ("%d left"):format(w.stock) or nil
			local only = e.npc and w.item and not holiday and T.When(facts, ("ware:%s:%s"):format(e.npc, w.item))
			local when
			if only then
				local hols = {}
				for id in pairs(only) do hols[#hols + 1] = R.HolidayName(id) or "a holiday" end
				table.sort(hols)
				when = "during " .. table.concat(hols, " or ")
			end
			if w.item then ours[w.item] = true end
			-- whether it could be bought then (the reading character's), and whether it starts a quest
			rows[#rows + 1] = itemRow(w.item, join({ price(w), stock, when, w.purchasable == false and "not buyable then" or nil,
				w.queststart and "starts a quest" or nil }, "  "))
			n = n + 1
		end
	end
	if v then
		local own, gone = M.standingWith(e.npc), {}
		for _, w in ipairs(v.rows) do
			if w.item and not ours[w.item] then
				ours[w.item] = true
				if mine and mine.whole then
					gone[#gone + 1] = itemRow(w.item, "Not on sale when you looked", { unseen = true })
				else
					rows[#rows + 1] = itemRow(w.item, join({ M.wareCost(w, own), M.wareStock(w) }, "  "))
					n = n + 1
				end
			end
		end
		for _, r in ipairs(gone) do rows[#rows + 1] = r end
	end
	if mine and not mine.whole then
		rows[#rows + 1] = { key = "vendor:unread", note = n > 0 and "Some of its wares went unread when you looked." or "Its wares went unread when you looked." }
	elseif #rows == 0 then
		rows[#rows + 1] = { key = "vendor:none", note = "It had nothing on sale when you looked." }
	end
	return rows, nil, n
end

-- Teaches: the player's own read of its lessons (each what it needs, its cost, and whether the
-- character playing knows its spell: the game's answer; no column where the game says nothing), else
-- other players' (their needs, their price at this character's standing). A read with a filter on says
-- so at the foot. Returns the rows, their columns and how many lessons; nothing when neither read them
function M.teachRows(e)
	local rows = {}
	if e.trainer then
		-- A profession's recipe says nothing of being known: measured 2026-12-05 through the strip on a
		-- character with no profession, C_SpellBook.IsSpellKnown, IsPlayerSpell and C_TradeSkillUI.
		-- GetRecipeInfo's learned were all false for ten recipe spells (true there: it knows none) and
		-- both true for a spell of its spellbook; which answers truly for a recipe a character knows is
		-- not measured yet, so no recipe gets a value
		for _, w in ipairs(e.trainer.rows) do
			local need = (w.rank and w.rank > 0 and ("rank %d"):format(w.rank)) or (w.level and w.level > 0 and ("level %d"):format(w.level)) or ""
			local cost = (w.cost or 0) > 0 and (B.Fact(e, "trainerType") == TRAINER.pet and plural(w.cost, "point", "points") or money(w.cost)) or ""
			local known
			if w.spell and not (C.ProfessionSpells or {})[w.spell] then known = R.SpellKnown(w.spell) end
			known = known == true and "Yes" or known == false and "No" or ""
			if w.item then
				rows[#rows + 1] = itemRow(w.item, "", { cols = { need, cost, "" } })
			elseif w.spell then
				rows[#rows + 1] = { key = "spell:" .. w.spell, name = R.SpellName(w.spell) or "A spell the game has not sent yet",
					icon = R.SpellIcon(w.spell) or NO_ICON, right = "", cols = { need, cost, known }, link = { spell = w.spell } }
			end
		end
		local cols = M.columns({ "Needs", "Cost", "Known" }, rows)
		if not e.trainer.whole then
			local why = (e.trainer.filtered and "A filter hid some lessons when you looked.") or (e.trainer.hid and "Some lessons were hidden when you looked.")
				or "Whether a filter hid some lessons when you looked is not known."
			rows[#rows + 1] = { key = "trainer:partial", note = why }
		end
		return rows, cols, #e.trainer.rows
	end
	local t = e.npc and C.Claims.Trainer(e.npc)
	if not t then return rows, nil, nil end
	local own = M.standingWith(e.npc)
	for _, w in ipairs(t.rows) do
		-- its needs: a level and a skill's rank, each it has ("level 34  Poisons 1"); a skill the
		-- game does not name, its rank alone ("rank 1")
		local need = join({ w.level and w.level > 0 and ("level %d"):format(w.level) or nil,
			w.rank and w.rank > 0 and ("%s %d"):format(w.skill and R.SkillLineName(w.skill) or "rank", w.rank) or nil }, "  ")
		rows[#rows + 1] = { key = "cspell:" .. (w.spell or 0), name = R.SpellName(w.spell) or "A spell the game has not sent yet",
			icon = R.SpellIcon(w.spell) or NO_ICON, right = join({ need, M.prices(w.cost, own) }, "  "), link = { spell = w.spell } }
	end
	return rows, nil, #t.rows
end

-- Services: what it offers (its windows and gossip, the player's and other players'), and repairs.
-- No "used" dates: those are How we know's
function M.serviceRows(e)
	local rows = {}
	for _, what in ipairs(B.Services(e)) do
		if SERVICE[what] then rows[#rows + 1] = { key = "svc:" .. what, kind = "fact", name = SERVICE[what], right = "", atlas = "chatballon" } end
	end
	local repairs = B.Fact(e, "repair")
	if repairs or (repairs == nil and e.claims and e.claims.repairs) then
		rows[#rows + 1] = { key = "svc:repair", kind = "fact", name = "Repairs your gear", right = "", atlas = REPAIR_ATLAS }
	end
	return rows
end

-- Flies to, by other players' records (a flight master whose map none of the player's characters
-- read): each route's far end (its master named), its price at this character's standing, time, stops
function M.claimFlightRows(e)
	local rows = {}
	local CL = C.Claims
	local node = e.npc and CL.Flight(e.npc)
	if not node then return rows end
	local own = M.standingWith(e.npc)
	for _, r in ipairs(CL.Routes(node) or {}) do
		local master = CL.Master(r.to)
		local time = r.seconds and ("%d:%02d"):format(math.floor(r.seconds / 60), r.seconds % 60) or nil
		local words = join({ M.prices(r.cost, own), time, #r.hops > 2 and plural(#r.hops - 2, "stop", "stops") or nil }, "  ")
		local row = master and M.claimThingRow({ npc = master }, words)
			or { key = "cflight:" .. r.to, name = M.nodeName(r.to) or "A flight point not named", right = words, dim = true, unseen = true }
		row.key = "cflight:" .. r.to
		rows[#rows + 1] = row
	end
	table.sort(rows, function(a, b) return (a.name or "") < (b.name or "") or (a.name == b.name and a.key < b.key) end)
	return rows
end

-- Quests: what to hand in and take there first (the player's own lists of it), then the quests other
-- players' records say it gives or takes that the player's lists lack. A quest is one row whatever its
-- roles here (R16 brd: Theodora's page listed The Rise of the Machines once as offered to the player and
-- again as handed in there, by other players' records): the roles other players' records add join the
-- row's words ("offered to you, hand-in here"). Two quests that share a title (a chain's parts) are two
-- quests, two rows.
local STARTS, ENDS = "starts here", "hand-in here"
function M.questRowsOf(e)
	local qs, state = questsOf(e), {}
	for _, q in ipairs(qs) do state[q] = questState(e, q) end
	table.sort(qs, function(a, b)
		local sa, sb = QUEST_ORDER[state[a]], QUEST_ORDER[state[b]]
		if sa ~= sb then return sa < sb end
		return a < b
	end)
	local c = e.claims or {}
	local gives, takes = c.offers or {}, c.takes or {}
	-- what other players' records say of quest q here that the player's own words (s) do not
	local function claimed(q, s)
		return gives[q] and not e.offers[q] and STARTS or nil,
			takes[q] and not e.handins[q] and s ~= "takes" and s ~= "ready" and ENDS or nil
	end
	local rows, mine = {}, {}
	for _, q in ipairs(qs) do
		local s = state[q]
		mine[q] = true
		local by = e.handins[q]
		local done = s == "done" and by and by[me()]
		local starts, ends = claimed(q, s)
		rows[#rows + 1] = { key = "quest:" .. q, name = questTitle(q) or "A quest the game has not sent yet", atlas = ICONS[s] or ART.quest,
			right = join({ done and ("turned in %s"):format(day(done)) or QUEST_WORDS[s], starts, ends }, ", "),
			link = { quest = q }, go = P.thing("quest:" .. q) }
	end
	local theirs = {}
	for _, set in ipairs({ gives, takes }) do
		for q in pairs(set) do
			if not mine[q] then mine[q], theirs[#theirs + 1] = true, q end
		end
	end
	table.sort(theirs)
	for _, q in ipairs(theirs) do
		local starts, ends = claimed(q)
		rows[#rows + 1] = { key = "cquest:" .. q, name = questTitle(q) or M.questLabel(q),
			atlas = starts and ART.quest or ART.ready, right = join({ starts, ends }, ", "),
			link = { quest = q }, go = P.thing("quest:" .. q) }
	end
	return rows
end

-- What it is, as other players' records say where the player's read says nothing: its levels,
-- classification and creature type, the side it is for (EG Link's); Drop Tables' levels where no
-- other read has any
function M.claimCreatureRows(e)
	local rows = {}
	local c = e.claims
	if not (c and e.npc) then return rows end
	if c.lo and not e.level then
		rows[#rows + 1] = { key = "ccr:level", kind = "fact", name = "Level", right = c.hi and c.hi ~= c.lo and ("%d-%d"):format(c.lo, c.hi) or tostring(c.lo) }
	elseif not e.level and c.drops and c.drops.lo then
		local dt = c.drops
		rows[#rows + 1] = { key = "ccr:level", kind = "fact", name = "Level", right = dt.hi and dt.hi ~= dt.lo and ("%d-%d"):format(dt.lo, dt.hi) or tostring(dt.lo) }
	end
	-- each where our row shows nothing of it (its type the client's name of it, the pack's)
	if CLASS[c.class or ""] and not CLASS[e.class or ""] then rows[#rows + 1] = { key = "ccr:class", kind = "fact", name = "Kind", right = CLASS[c.class] } end
	if c.ctype and not M.typeName(e) then rows[#rows + 1] = { key = "ccr:type", kind = "fact", name = "Type", right = c.ctype } end
	if M.SIDE[c.side or ""] then rows[#rows + 1] = { key = "ccr:side", kind = "fact", name = "Side", right = M.SIDE[c.side] } end
	return rows
end

-- The count sections of what its windows gave, every record's apart (the evidence How we know
-- shows): the player's own loot (Loot's tallies, a node's, an object's windows), other players' (EG
-- Link's, M.claimLootSections), Forever Drop Tables' corpses. Each item row carries n, how many times
-- it came. Labels name whose: " (your loot)", " (EG Link)", " (Drop Tables)"
M.OURS, M.EG = " (your loot)", " (EG Link)"
function M.lootCountSections(e)
	local out = {}
	if e.npc then
		for _, ms in ipairs(M.mobSections(e.npc)) do out[#out + 1] = { label = ms.label .. M.OURS, right = ms.right, rows = ms.rows } end
	elseif e.object and Src.Loot() and Src.Loot().Node and Src.Loot().Node(e.object) then
		local D = Src.Loot()
		local o = D.Node(e.object)
		out[#out + 1] = { label = (NODE_VERB[o.kind] or "Gave") .. M.OURS, right = ("of %d"):format(o.n),
			rows = mobRows({ times = o.n, coin = (o.c or 0) / o.n, drops = D.Drops(o.i, o.n) }) }
	elseif next(e.gave or {}) then
		local rows, gave = {}, {}
		for id in pairs(e.gave) do gave[#gave + 1] = id end
		table.sort(gave, function(a, b) return e.gave[a] > e.gave[b] or (e.gave[a] == e.gave[b] and a < b) end)
		for _, id in ipairs(gave) do rows[#rows + 1] = itemRow(id, ("%d in all"):format(e.gave[id]), { n = e.gave[id] }) end
		out[#out + 1] = { label = "Gave" .. M.OURS, right = e.opened == 1 and "opened once" or ("opened %d times"):format(e.opened), rows = rows }
	end
	if e.claims then
		for _, s in ipairs(M.claimLootSections(e.npc and "npc" or "object", e.npc or e.object, e.npc and "Drops" or "Gave", M.EG)) do out[#out + 1] = s end
		-- Drop Tables' counts of its corpses: each item's corpses of those opened, skinning's of those
		-- skinned; solo and in groups apart, a group's no share a kill (its corpses' share unknown)
		local dt = e.claims.drops
		if dt and (dt.opened > 0 or (dt.skinned or 0) > 0) then
			local function counts(label, list, of, title, share, top)
				local rows = top or {}
				table.sort(list, function(a, b) return a.drops > b.drops or (a.drops == b.drops and a.item < b.item) end)
				for _, it in ipairs(list) do
					rows[#rows + 1] = itemRow(it.item, "", { dim = true, n = it.drops,
						cols = { ("%d of %d"):format(it.drops, of), M.perKill(share, it.drops, of), M.each(it.drops, it.qty) } })
				end
				if #rows > 0 then out[#out + 1] = { label = label .. DT, right = "", cols = M.columns({ title, "A kill", "Each" }, rows), rows = rows } end
			end
			if dt.solo.opened > 0 then counts("Drops", dt.solo.items, dt.solo.opened, "Opened", M.dropShare(dt), M.dropCorpseRows(dt)) end
			local g = M.dropGroups(dt)
			if g.opened > 0 then
				counts("Drops, in groups", g.items, g.opened, "Opened", nil, { { key = "cdt:groups", name = "Corpses", right = tostring(g.kills), dim = true } })
			end
			if (dt.skinned or 0) > 0 then counts("Skinned", dt.skins, dt.skinned, "Skinned") end
		end
	end
	return out
end

-- The ways a thing gives items, every record's put together: { [way] = { { id, name, n (the most any
-- one record counted), quest (the quests it came for alone, when it came on one only) } } }, each
-- way's items most often given first. A count section's way is its words' (M.wayOfVerb: Skinned,
-- Mined...); a group's corpses and a quest's drops are the corpse's own way
local LOOT_LIST = { drop = "Drops", skin = "Skinned", pick = "Pickpocketed", mine = "Mined", herb = "Herbs gathered", open = "Opened", fish = "Fished", inside = "Contains" }
M.LOOT_LIST = LOOT_LIST
function M.lootWays(e)
	local by, at = {}, {}
	local base = e.npc and "drop" or "open"
	for _, s in ipairs(M.lootCountSections(e)) do
		local words = s.label:gsub(" %b()$", "")
		local way = M.wayOfVerb(words, base)
		local quest = words:match(", on its quest, for (.+)$") or (words:find(", on its quest") and true) or nil
		by[way], at[way] = by[way] or {}, at[way] or {}
		for _, r in ipairs(s.rows) do
			local id = r.link and r.link.item
			if id then
				local t = at[way][id]
				if not t then
					t = { id = id, name = r.name, n = 0, quests = {}, plain = false }
					at[way][id], by[way][#by[way] + 1] = t, t
				end
				t.n = math.max(t.n, r.n or 0)
				if quest then t.quests[#t.quests + 1] = quest else t.plain = true end
			end
		end
	end
	for way, list in pairs(by) do
		if #list == 0 then by[way] = nil end
		table.sort(list, function(a, b) return a.n > b.n or (a.n == b.n and a.id < b.id) end)
	end
	return by
end
-- an item a way gives as a row: its name, how many times it came ("3 seen"; no rate), the quest it
-- came on alone
local function lootRow(t, counted)
	local only
	if not t.plain then
		local named
		for _, q in ipairs(t.quests) do if q ~= true then named = q end end
		only = named and ("only on %s"):format(named) or "only on a quest"
	end
	return itemRow(t.id, join({ counted and t.n > 0 and ("%d seen"):format(t.n) or nil, only }, "  "))
end
-- the page's Drops (a creature's; an object's Gives): its corpse's items by name while few, else one
-- door row to their list; each other way (skinning, pickpockets, mining, herbs) one door row to the same
-- list, named as an item's page names the way. nil when nothing is known to come from it
M.FEW = 3
local LOOT_SKILL = { skin = 393, mine = 186, herb = 182, fish = 356 }
local LOOT_ICON = { drop = [[Interface\Icons\INV_Misc_Bag_08]], open = [[Interface\Icons\INV_Misc_Bag_08]],
	inside = [[Interface\Icons\INV_Misc_Bag_08]], pick = COIN_ICON }
local function lootIcon(way)
	local skill = LOOT_SKILL[way]
	if skill and C.ProfessionIcons and C.ProfessionIcons[skill] then return C.ProfessionIcons[skill] end
	return LOOT_ICON[way] or [[Interface\Icons\INV_Misc_Bag_08]]
end
function M.lootSection(e)
	local by = M.lootWays(e)
	if not next(by) then return nil end
	local go = P.thing(levelKey(e, "loot"))
	local first = e.npc and "drop" or nil
	if not first then
		for _, w in ipairs({ "open", "mine", "herb", "fish", "inside", "skin", "pick", "drop" }) do if by[w] then first = w break end end
	end
	local rows = {}
	local list = by[first] or {}
	if #list > 0 and #list <= M.FEW then
		for _, t in ipairs(list) do rows[#rows + 1] = lootRow(t, false) end
	elseif #list > M.FEW then
		rows[#rows + 1] = { key = "loot:" .. first, name = ("%d items"):format(#list), right = names(list, 2), icon = lootIcon(first), go = go }
	end
	for _, g in ipairs(M.GET) do
		local l = g.way ~= first and by[g.way]
		if l then
			rows[#rows + 1] = { key = "loot:" .. g.way, name = ("%s (%d)"):format(LOOT_LIST[g.way] or g.list, #l), right = names(l, 2), icon = lootIcon(g.way), go = go }
		end
	end
	if #rows == 0 then return nil end
	return { label = e.npc and "Drops" or "Gives", right = "", rows = rows }
end
-- the level behind it: every way's items, most often given first, each with how many times it came
function M.lootLevelSections(e)
	local out, by = {}, M.lootWays(e)
	for _, w in ipairs({ "drop", "open", "skin", "pick", "mine", "herb", "fish", "inside" }) do
		if by[w] then
			local rows = {}
			for _, t in ipairs(by[w]) do rows[#rows + 1] = lootRow(t, true) end
			out[#out + 1] = { label = LOOT_LIST[w], right = tostring(#rows), rows = rows }
		end
	end
	return out
end

-- How we know: the thing's page's last row, a door to where its facts came from
function M.thingHowDoor(e)
	local from = {}
	if not e.unseen then from[#from + 1] = "Your play" end
	local c = e.claims
	if c and (c.build or (e.npc and (C.Claims.Vendor(e.npc) or C.Claims.Trainer(e.npc))) or #C.Claims.LootOf(e.npc and "npc" or "object", e.npc or e.object) > 0) then
		from[#from + 1] = #from == 0 and "Other players" or "other players"
	end
	if c and c.drops then from[#from + 1] = "Drop Tables" end
	local words = #from > 0 and table.concat(from, ", ") or "Sources"
	return { label = "How we know", right = "", how = true, rows = { { key = "how", kind = "door", name = words, right = "", icon = NOTE_ICON, go = P.thing(levelKey(e, "known")) } } }
end
-- a day as the item page says one: "4 Dec"
local function dayWords(t)
	if not (t and t > 0) then return nil end
	return tonumber(date("%d", t)) .. date(" %b", t)
end
-- other players' records as the player reads them, plainly and short: "EG Link, 3+ players" (the
-- player, 2026-12-11: no build or file talk on a page; the Credits page names the source whole)
local function egWords(build, sources, dataset)
	return join({ "EG Link", sources and ("%d+ players"):format(sources) or nil }, ", ")
end
-- The How we know level of a thing: plain sentences of where its facts came from (when the player
-- last saw it and where, what they read of it and when, what other players' records hold of it and
-- from which game build and how many players' files, what Drop Tables counted), then the counts its
-- windows gave each record (M.lootCountSections) and the credits
function M.thingHowSections(e)
	local rows = {}
	local function say(key, words) rows[#rows + 1] = { key = "nhow:" .. key, note = words } end
	local CL, c = C.Claims, e.claims
	if e.unseen then
		say("place", "You have not visited it. Where it stands is where other players' records put it.")
	else
		local newest, at
		for m, t in pairs(e.maps) do if not isWide(m) and (t or 0) > 0 and (not at or t > at) then newest, at = m, t end end
		if newest then say("place", ("You last saw it in %s on %s."):format(zoneName(newest), dayWords(at)))
		else say("place", "Where you saw it was not recorded.") end
	end
	local used = {}
	for what, t in pairs(e.windows or {}) do
		if SERVICE[what] and (t or 0) > 0 then used[#used + 1] = { what = what, t = t } end
	end
	table.sort(used, function(a, b) return a.what < b.what end)
	for _, u in ipairs(used) do say("used:" .. u.what, ("You first used it as %s on %s."):format(SERVICE[u.what]:lower(), dayWords(u.t))) end
	if e.vendor then
		say("shop", ("You read its shop on %s%s."):format(dayWords(e.vendor.time) or "a day not recorded", e.vendor.whole and ", every ware" or ", in part"))
	end
	local v = e.npc and CL.Vendor(e.npc)
	if v then
		say("theirshop", ("Other players read its shop (%s)."):format(egWords(v.build, v.sources)))
		if e.vendor and e.vendor.whole then
			local ours, gone = {}, 0
			for _, w in ipairs(e.vendor.rows) do if w.item then ours[w.item] = true end end
			for _, w in ipairs(v.rows) do if w.item and not ours[w.item] then gone = gone + 1 end end
			if gone > 0 then
				say("gone", ("%s other players saw on sale here %s not on sale when you looked; why is not known."):format(
					plural(gone, "ware", "wares"), gone == 1 and "was" or "were"))
			end
		end
	end
	if e.trainer then
		say("lessons", ("You read its lessons on %s%s."):format(dayWords(e.trainer.time) or "a day not recorded", e.trainer.whole and "" or ", in part"))
	end
	local lessons = e.npc and CL.Trainer(e.npc)
	if lessons then say("theirlessons", ("Other players read its lessons (%s)."):format(egWords(lessons.build, lessons.sources))) end
	local looted = e.npc and select(4, M.killWorth(e.npc))
	if looted and looted > 0 then say("looted", ("You looted %s of its corpses."):format(looted == 1 and "one" or tostring(looted))) end
	local said = {}
	for _, key in ipairs(CL.LootOf(e.npc and "npc" or "object", e.npc or e.object)) do
		local l = CL.Loot(key)
		if l then
			local words = egWords(l.build, l.sources)
			if not said[words] then
				said[words] = true
				say("theirloot:" .. key, ("Other players looted it (%s)."):format(words))
			end
		end
	end
	local dt = c and c.drops
	if dt and (dt.corpses or 0) > 0 then
		local levels = dt.lo and (dt.hi and dt.hi ~= dt.lo and (", levels %d-%d"):format(dt.lo, dt.hi) or (", level %d"):format(dt.lo)) or ""
		say("dt", ("%s counted %s%s%s."):format((C.Claims.DropSource() or {}).name or "Drop Tables", plural(dt.corpses, "corpse", "corpses"),
			levels, dt.beta > 0 and (", %d of them on the beta"):format(dt.beta) or ""))
		for _, r in ipairs(dt.betaReports or {}) do
			say("dtbeta:" .. r.map, ("On the beta, %s killed on map %d, with no place recorded."):format(
				r.kills == 1 and "one was" or (r.kills .. " were"), r.map))
		end
	end
	local node = e.npc and CL.Flight(e.npc)
	if node then
		local seen = {}
		for _, r in ipairs(CL.Routes(node) or {}) do
			local words = egWords(r.build, r.sources)
			if not seen[words] then
				seen[words] = true
				say("routes:" .. r.to, ("Other players flew its routes (%s)."):format(words))
			end
		end
	end
	if c and c.build then say("record", ("Other players recorded it (%s)."):format(egWords(c.build, c.sources))) end
	local cp = e.npc and CL.CreaturePay(e.npc)
	if cp then say("pay", ("Kill reputation and XP come from %s."):format(egWords(cp.build, cp.sources, "creatures"))) end
	local out = { { label = "Records", right = "", rows = rows } }
	for _, s in ipairs(M.lootCountSections(e)) do out[#out + 1] = s end
	out[#out + 1] = { label = "Credits", right = "", rows = { { key = "nhow:credits", kind = "door", name = "Credits", right = "", go = P.thing("credits:1"), icon = NOTE_ICON } } }
	return out
end

-- a loot key's side (Claims.Loot's) as the way an item came from it
M.LOOT_FROM = { npc = "Dropped by", object = "Comes from", item = "Contained in", fishing = "Fished in" }
-- What other players recorded of item id (Claims.lua's item index): who sells it (the price at the
-- player's standing, M.priceAt; every standing's on the seller's page), and each way it came (a corpse, skinning or
-- gathering, an object, a container, a zone's fishing), each with its sample beside it (how many of how many, never
-- a rate made of it alone), and a container's own windows (what it holds); under labels saying
-- whose, the source last
function M.claimItemSections(id, thingRow, pace)
	local out = {}
	thingRow = thingRow or M.thingRows(pace)
	local ci = C.Claims.Item(id) or { vendors = {}, loot = {}, dropped = {}, skinned = {} }
	local function section(label, rows, titles, way)
		if #rows == 0 then return end
		table.sort(rows, byDistance)
		out[#out + 1] = { label = label .. M.EG, right = tostring(#rows), rows = rows, cols = titles and M.columns(titles, rows), way = way }
	end
	-- each seller's read its own Source row: the seller, how many players' files, its build
	local sells, reads = {}, {}
	for _, npc in ipairs(ci.vendors) do
		local v = C.Claims.Vendor(npc)
		local prices
		for _, w in ipairs(v and v.rows or {}) do
			if w.item == id then prices = M.wareCost(w, M.standingWith(npc), true) end
		end
		local row = thingRow({ npc = npc }, prices)
		row.src, row.cost = "npc:" .. npc, prices
		sells[#sells + 1] = row
		if v and C.Claims.Source(v.build, "vendors") then
			reads[#reads + 1] = { key = "ci:read:" .. npc, name = row.name, right = v.sources and ("%d+ players"):format(v.sources) or "",
				dim = true, unseen = row.unseen, icon = row.icon, atlas = row.atlas }
		end
	end
	section("Sold by", sells, nil, "sell")
	table.sort(reads, function(a, b) return a.name < b.name or (a.name == b.name and a.key < b.key) end)
	local ways, order, wayOf = {}, {}, {}
	for _, key in ipairs(ci.loot) do
		if pace then pace() end
		local l = C.Claims.Loot(key)
		if l and l.id and l.windows > 0 then
			local got
			for _, it in ipairs(l.items) do if it.item == id then got = it end end
			if got and M.LOOT_FROM[l.side] then
				-- the way: a corpse, an object, a container, a zone's fishing (its ID a map's); a
				-- spell's (skinning, gathering, opening) by the game's own name of the spell; a quest's
				-- drops and a group's corpses apart
				local label = (l.spell and (verb(R.SpellName(l.spell) or "Gathered") .. " from") or M.LOOT_FROM[l.side]) .. M.lootWay(l)
				-- a quest item of a |quest key by each quest's own counts, never the key's
				local counts = M.itemWindowCounts(id, key, l, got)
				for _, k in ipairs(counts) do
					local label = k.quest and ("%s, for %s"):format(label, M.questLabel(k.quest)) or label
					if not ways[label] then ways[label], order[#order + 1], wayOf[label] = {}, label, M.lootKind(l) end
					local values = { ("%d of %d"):format(k.got.drops, k.windows), M.perKill(k.share, k.got.drops, k.windows),
						M.each(k.got.drops - k.got.shared, k.got.quantity) }
					local row
					if l.side == "item" then
						row = itemRow(l.id, "", { dim = true })
					elseif l.side == "fishing" then
						row = { name = zoneName(l.id), right = "", go = P.list("zone", l.id, zoneName(l.id)), atlas = "poi-town", map = l.id, dim = true }
					else
						row = thingRow(l.side == "npc" and { npc = l.id } or { object = l.id })
					end
					row.key = "ci:" .. key .. (k.quest and ("|q" .. k.quest) or "")
					row.src, row.n = l.side == "fishing" and ("zone:" .. l.id) or (l.side .. ":" .. l.id), k.got.drops
					local w = ways[label]
					w[#w + 1] = M.valuesRow(row, values)
				end
			end
		end
	end
	table.sort(order)
	for _, label in ipairs(order) do section(label, ways[label], { "Looted", "A kill", "Each", "Where" }, wayOf[label]) end
	-- group-loot rolls for boss encounters (EG Link's loot.rolls by quality threshold: group-loot
	-- observations, distinct from individual corpse windows)
	local rollRows = {}
	for _, rkey in ipairs(C.Claims.ItemRolls(id)) do
		local rl = C.Claims.Roll(rkey)
		if rl and rl.encounter then
			local total = rl.kills + rl.unconfirmed
			for _, it in ipairs(rl.items) do
				if it.item == id and total > 0 then
					local enc = C.Claims.Encounter(rl.encounter)
					local ename = M.encounterName(rl.encounter)
					local inst = enc and enc.map and C.Claims.Instance(enc.map)
					local th = M.thresholdName(rl.threshold)
					local row = { key = "croll:" .. rkey, name = ename, right = "", atlas = ATLAS.creature,
						go = P.thing("encounter:" .. rl.encounter), src = "encounter:" .. rl.encounter, n = it.drops, dim = true }
					rollRows[#rollRows + 1] = M.valuesRow(row, { ("%d of %d"):format(it.drops, total), th,
						M.each(it.drops, it.quantity), inst and inst.name or "" })
				end
			end
		end
	end
	section("Rolled in (group loot)", rollRows, { "Rolled", "Threshold", "Each", "Instance" }, "roll")
	-- a container's: what its windows held
	for _, s2 in ipairs(M.claimLootSections("item", id, "Contains")) do out[#out + 1] = s2 end
	-- the Source: whose, each seller's read (how many players), the credits; no builds (the player,
	-- 2026-12-11: no build or file talk on a page)
	local src = #out > 0 and C.Claims.Source(nil, "loot")
	if src then
		local rows = { { key = "ci:src", kind = "fact", name = src.name, right = "", dim = true } }
		for _, r in ipairs(reads) do rows[#rows + 1] = r end
		rows[#rows + 1] = { key = "ci:credits", kind = "door", name = "Credits", right = "", go = P.thing("credits:1"), icon = NOTE_ICON }
		out[#out + 1] = { label = "Source", right = "", rows = rows, way = "how" }
	end
	-- Drop Tables' corpses that held it, under its own name: each creature's corpses with it of those
	-- opened (skinned)
	local beta, corpses, dts = 0, 0, 0
	-- each way: its list of creatures, and of each its counts (solo, in groups, skinning)
	for _, way in ipairs({
		{ list = ci.dropped, label = "Dropped by", of = "opened", counts = function(dt) return dt.solo end, share = M.dropShare, way = "drop" },
		{ list = ci.dropped, label = "Dropped by, in groups", of = "groups", counts = M.dropGroups, way = "drop" },
		{ list = ci.skinned, label = "Skinned from", of = "skinned", title = "Skinned", way = "skin",
			counts = function(dt) return { opened = dt.skinned or 0, items = dt.skins } end } }) do
		local rows = {}
		for _, npc in ipairs(way.list) do
			if pace then pace() end
			local dt = C.Claims.Drops(npc)
			local c = dt and way.counts(dt)
			local of = c and c.opened or 0
			for _, it in ipairs(c and c.items or {}) do
				if it.item == id and of > 0 then
					local row = M.valuesRow(thingRow({ npc = npc }), { ("%d of %d"):format(it.drops, of),
						way.share and M.perKill(way.share(dt), it.drops, of) or "", M.each(it.drops, it.qty) })
					row.key = "cdt:" .. way.of .. ":" .. npc
					row.src, row.n = "npc:" .. npc, it.drops
					rows[#rows + 1] = row
					beta, corpses, dts = beta + dt.beta, corpses + dt.corpses, dts + 1
				end
			end
		end
		if #rows > 0 then
			table.sort(rows, byDistance)
			out[#out + 1] = { label = way.label .. DT, right = tostring(#rows), rows = rows, way = way.way,
				cols = M.columns({ way.title or "Opened", "A kill", "Each", "Where" }, rows) }
		end
	end
	if dts > 0 then out[#out + 1] = { label = "Source" .. DT, right = "", rows = M.dropSourceRows({ beta = beta, corpses = corpses }, "cidt"), way = "how" } end
	return out
end

-- a quest's page: who gives it and who takes it
-- points of a map (thousandths) as a place of no thing: its spots, as an object's (B.ObjectSpots); nil
-- on a map with no size (an instance)
function M.pointsPlace(map, pts)
	local m = C.Map(map)
	if not (m and pts and #pts > 0) then return nil end
	local yd = {}
	for i, p in ipairs(pts) do yd[i] = { x = p.x / 1000 * m.w, y = p.y / 1000 * m.h } end
	return { spots = B.ObjectSpots(yd, T.WINDOW), areas = {} }
end
-- maps of a quest's places ({ [map] = points }) as rows named name, one a map in its zone's name
-- order: the zone's name at the right, its spots in the preview, a door to the zone's list
function M.placeRows(prefix, maps, name, atlas)
	local out = {}
	for map, pts in pairs(maps) do
		out[#out + 1] = { key = prefix .. map, name = name, right = zoneName(map), map = map, placed = M.pointsPlace(map, pts),
			atlas = atlas, go = P.list("zone", map, zoneName(map)) }
	end
	table.sort(out, function(a, b) return a.right < b.right or (a.right == b.right and a.key < b.key) end)
	return out
end
M.FREQUENCY = { [1] = "daily", [2] = "weekly" }
-- A quest's page: ours first, in the page's one order (what it is, who gives and takes it, what it
-- gives, what it asks, the creatures for it, where it was done and where the map put it), then what
-- other players recorded (M.claimQuestSections)
function M.questSections(q)
	local out = {}
	local pmap, px, py = player()
	local Q = B.Quest(bs.book, q)
	local function section(label, rows, right) if #rows > 0 then out[#out + 1] = { label = label, right = right or tostring(#rows), rows = rows } end end
	local rows = {}
	if Q then
		local kind = join({ M.FREQUENCY[Q.frequency], Q.repeatable and "repeatable" or nil, Q.trivial[me()] and "grey to you" or nil }, ", ")
		if kind ~= "" then rows[#rows + 1] = { key = "q:kind", kind = "fact", name = "Kind", right = kind } end
		local line = Q.line and R.QuestLineName(q, Q.lineMap) -- never a bare ID: a line the game names
		if line then rows[#rows + 1] = { key = "q:line", kind = "fact", name = "Quest line", right = line } end
	end
	section("Quest", rows, "")
	local gives, takes = {}, {}
	for _, e in ipairs(FX.byQuest[q] or {}) do
		local here = pmap and e.maps[pmap]
		if e.offers[q] then gives[#gives + 1] = M.thingRow(e, here and pmap or nil, here and true or false, px, py) end
		if B.Takes(e, q) then takes[#takes + 1] = M.thingRow(e, here and pmap or nil, here and true or false, px, py) end
	end
	table.sort(gives, byDistance)
	table.sort(takes, byDistance)
	section("Given by", gives)
	section("Handed in at", takes)
	-- what it gave and took, as one character's records say: this character's newest reward window
	-- (what it offered, what its hand-in took) and their turn-in after it (the coin and experience it
	-- paid them, at their level); with none of theirs, another character's, the section saying so
	local who = Q and (Q.handin[me()] or Q.turnin[me()]) and me()
	if Q and not who then
		local best
		for c, h in pairs(Q.handin) do if not best or (h.t or 0) > best then who, best = c, h.t or 0 end end
		if not who then for c, tn in pairs(Q.turnin) do if not best or (tn.t or 0) > best then who, best = c, tn.t or 0 end end end
	end
	local h, tn = who and Q.handin[who], who and Q.turnin[who]
	if h and tn and h.t and tn.t and tn.t < h.t then tn = nil end -- a turn-in before the window: another time's
	local whose = who and who ~= me() and "another character" or ""
	rows = {}
	local function items(list, words, keyPrefix)
		local ids = {}
		for id in pairs(list or {}) do ids[#ids + 1] = id end
		table.sort(ids)
		for _, id in ipairs(ids) do
			local n = list[id]
			rows[#rows + 1] = itemRow(id, join({ words, n > 1 and ("x%d"):format(n) or nil }, "  "), { key = keyPrefix .. id })
		end
	end
	if h then
		items(h.rewards, nil, "q:reward:")
		items(h.choices, "a choice", "q:choice:")
		local cs = {}
		for id in pairs(h.currencies or {}) do cs[#cs + 1] = id end
		table.sort(cs)
		for _, id in ipairs(cs) do
			rows[#rows + 1] = { key = "q:currency:" .. id, name = R.CurrencyName(id) or "A currency", icon = R.CurrencyIcon(id) or NO_ICON,
				right = ("x%d"):format(h.currencies[id]) }
		end
		for spell in tostring(h.spells or ""):gmatch("%d+") do
			spell = tonumber(spell)
			rows[#rows + 1] = { key = "q:spell:" .. spell, name = R.SpellName(spell) or "A spell the game has not sent yet",
				icon = R.SpellIcon(spell) or NO_ICON, right = "", link = { spell = spell } }
		end
		if (h.skill or 0) > 0 then rows[#rows + 1] = { key = "q:skill", name = "Skill points", right = tostring(h.skill) } end
	end
	local coin = (tn and tn.coin) or (h and h.coin)
	if (coin or 0) > 0 then rows[#rows + 1] = { key = "q:coin", name = "Coin", right = money(coin), icon = COIN_ICON } end
	local xp = (tn and tn.xp) or (h and h.xp)
	if (xp or 0) > 0 then rows[#rows + 1] = { key = "q:xp", name = "Experience", right = tostring(xp) } end
	section("Gives", rows, whose)
	rows = {}
	items(h and h.took, nil, "q:took:")
	section("Asks", rows, whose ~= "" and whose or nil)
	-- the creatures whose tooltips named it
	rows = {}
	for npc in pairs(Q and Q.creatures or {}) do
		local e = bs.book.npcs[npc]
		if e then
			local here = pmap and e.maps[pmap]
			rows[#rows + 1] = M.thingRow(e, here and pmap or nil, here and true or false, px, py)
		end
	end
	table.sort(rows, byDistance)
	section("For it", rows)
	-- where each objective was done (any character's ticks), by the game's words of it, with this
	-- character's newest count; where the map put the quest and its offer
	rows = {}
	local objectives = {}
	for i in pairs(Q and Q.done or {}) do objectives[#objectives + 1] = i end
	table.sort(objectives)
	local mine = Q and Q.ticks[me()] or {}
	for _, i in ipairs(objectives) do
		local tick = mine[i]
		local count = tick and tick.have and tick.need and ("%d/%d"):format(tick.have, tick.need) or nil
		local name = join({ R.QuestObjective(q, i) or ("Objective %d"):format(i), count }, "  ")
		for _, r in ipairs(M.placeRows("q:tick:" .. i .. ":", Q.done[i], name, ART.log)) do rows[#rows + 1] = r end
		if not next(Q.done[i]) then rows[#rows + 1] = { key = "q:tick:" .. i, name = name, right = "" } end
	end
	for _, r in ipairs(M.placeRows("q:area:", Q and Q.areas or {}, "Quest area", ART.log)) do rows[#rows + 1] = r end
	for _, r in ipairs(M.placeRows("q:offer:", Q and Q.lines or {}, "Offered", ART.quest)) do rows[#rows + 1] = r end
	section("Where", rows)
	-- other players' records, each in the page's section of its name (an item ours lists already
	-- once), the page's order kept; where they came from is How we know's
	local at = {}
	for i, s2 in ipairs(out) do at[s2.label] = i end
	local theirs = M.claimQuestSections(q, gives, takes)
	for _, s2 in ipairs(theirs) do
		local ours = at[s2.label] and out[at[s2.label]]
		if ours then
			local have = {}
			for _, r in ipairs(ours.rows) do if r.link and r.link.item then have[r.link.item] = true end end
			for _, r in ipairs(s2.rows) do
				if not (r.link and r.link.item and have[r.link.item]) then ours.rows[#ours.rows + 1] = r end
			end
			if tonumber(ours.right) then ours.right = tostring(#ours.rows) end
		else
			out[#out + 1] = s2
		end
	end
	local ORDER = { Quest = 1, ["Given by"] = 2, ["Handed in at"] = 3, Gives = 4, ["Turn-in payouts"] = 5, Asks = 6, Actions = 7, ["For it"] = 8, Where = 9 }
	for i, s2 in ipairs(out) do s2.at = i end
	table.sort(out, function(a, b)
		local x, y = ORDER[a.label] or 8, ORDER[b.label] or 8
		if x ~= y then return x < y end
		return a.at < b.at
	end)
	if Q or #theirs > 0 then
		local words = join({ Q and "your play" or nil, #theirs > 0 and "other players' records" or nil }, " and ")
		out[#out + 1] = { label = "How we know", right = "", how = true, rows = { { key = "how", kind = "door", name = "From " .. words, right = "", icon = NOTE_ICON,
			go = P.thing("questknown:" .. q) } } }
	end
	return out
end
-- The How we know level of quest q: where its facts came from, in plain sentences, and the credits
function M.questHowSections(q)
	local rows = {}
	local Q = B.Quest(bs.book, q)
	if Q then rows[#rows + 1] = { key = "qhow:yours", note = "What your characters took, did and handed in comes from your play." } end
	local c = C.Claims.Quest(q)
	local s = c and C.Claims.Source(c.build, "quests.enUS")
	if s then
		rows[#rows + 1] = { key = "qhow:theirs", name = "Other players' records", right = egWords(c.build, c.sources, "quests.enUS") }
	end
	local qo = C.Claims.QuestObjectives(q)
	if qo then
		local src, kindN = 0, 0
		for _, t in pairs(qo.ticks or {}) do src, kindN = math.max(src, t.sources or 0), kindN + 1 end
		if qo.completed then src, kindN = math.max(src, qo.completed.sources or 0), kindN + 1 end
		if qo.failed then src, kindN = math.max(src, qo.failed.sources or 0), kindN + 1 end
		for _, g in ipairs(qo.gossip or {}) do src, kindN = math.max(src, g.sources or 0), kindN + 1 end
		for _, u in ipairs(qo.itemUses or {}) do src, kindN = math.max(src, u.sources or 0), kindN + 1 end
		local qs = C.Claims.Source(qo.build, "objectives")
		if qs and (kindN > 0 or qo.startItem or #(qo.itemDrops or {}) > 0) then
			rows[#rows + 1] = { key = "qhow:obj", note = ("Objective and item-use records come from %s."):format(egWords(qo.build, src > 0 and src or nil, "objectives")) }
		end
	end
	local ti = C.Claims.TurnIn(q)
	if ti and (#ti.obs > 0 or #ti.rewards > 0) then
		local src = 0
		for _, o in ipairs(ti.obs) do src = math.max(src, o.sources or 0) end
		rows[#rows + 1] = { key = "qhow:turnin", note = ("Turn-in payout and faction reward records come from %s."):format(
			egWords(ti.build, src > 0 and src or nil, "turn_ins")) }
	end
	return { { label = "Records", right = "", rows = rows },
		{ label = "Credits", right = "", rows = { { key = "qhow:credits", kind = "door", name = "Credits", right = "", go = P.thing("credits:1"), icon = NOTE_ICON } } } }
end

-- a character's newest of a table of reads keyed by character (Book's): this character's, else the
-- newest any character made, and whether it is another character's; nil for none
function M.mineElseNewest(per)
	if not per then return nil end
	local f, other = per[me()], false
	if not f then
		for _, x in pairs(per) do if not f or (x.t or 0) > (f.t or 0) then f, other = x, true end end
	end
	return f, other
end
M.ANOTHER = " (another character)"
-- a flight node's name: the client's own (WowCompanion_Travel's table, Sources' S.Travel), else the game's
-- list of a map our reads put it on; nil when neither names it
function M.nodeName(node)
	local T = C.Sources.Travel()
	local n = T and T.Data and T.Data.nodes and T.Data.nodes[node]
	if n and n.name then return n.name end
	for map in pairs(bs.book.taxis or {}) do
		local live = R.TaxiNodes(map)[node]
		if live and live.name then return live.name end
	end
end
-- a flight node as a row: the master our reads put there (its page), else the one others' records do,
-- else the point by its name (M.nodeName)
function M.nodeRow(node)
	local mine = bs.book.nodes and bs.book.nodes[node]
	local e = mine and FX.entryOf("npc:" .. mine.npc)
	local it
	if e then it = M.thingRow(e, nil, false)
	elseif C.Claims.Master(node) then it = M.claimThingRow({ npc = C.Claims.Master(node) })
	else it = { name = M.nodeName(node) or "A flight point not named", right = "", dim = true } end
	it.key = "fl:" .. node
	return it
end
-- A flight master's flight map (Book's e.flights, this character's newest read, else another
-- character's, the section saying so): each node it reaches (M.nodeRow) with its cost and the stops
-- the game's route makes on the way, by name; the nodes it cannot reach counted. Returns the rows,
-- their columns and whether the read is another character's
function M.flightRows(e)
	local f, other = M.mineElseNewest(e.flights)
	if not f then return {}, nil, false end
	local reachable, unreachable = R.FlightState("Reachable"), R.FlightState("Unreachable")
	local rows, cannot = {}, 0
	for _, r in ipairs(f.rows) do
		if reachable and r.reach == reachable and r.node ~= f.node then
			local hops = 0
			for _ in tostring(r.hops or ""):gmatch("%d+") do hops = hops + 1 end
			rows[#rows + 1] = M.valuesRow(M.nodeRow(r.node), { r.cost and money(r.cost) or "", r.hops and tostring(hops - 1) or "" })
		elseif unreachable and r.reach == unreachable then
			cannot = cannot + 1
		end
	end
	table.sort(rows, function(a, b) return a.name < b.name or (a.name == b.name and a.key < b.key) end)
	local cols = M.columns({ "Cost", "Stops", M.WHERE }, rows)
	if cannot > 0 then rows[#rows + 1] = { key = "fl:cannot", kind = "fact", name = "Can't reach", right = tostring(cannot), dim = true } end
	return rows, cols, other
end
-- The dungeon entrances on a map, from the client's own table (WowCompanion_Travel's entrances: its
-- continent and world place, its name): the map's parents walked up to its continent (a city under a
-- zone, a zone under a continent), each entrance's world place on that continent, then down the chain
-- the map the game puts at the point at each level (C_Map.GetMapInfoAtPosition) and its rectangle on
-- the level above (C_Map.GetMapRectOnMap), so only one the game puts on this map is on it, placed as its
-- thousandths; {} when that table is not there or the map has no continent. Kept a map (the table is
-- the client's: it never changes while the game runs)
M.entranceMemo = {}
function M.entrancesOn(map)
	if M.entranceMemo[map] then return M.entranceMemo[map] end
	local out = {}
	local T = C.Sources.Travel()
	local doors = T and T.Data and T.Data.entrances
	if not doors then return out end
	-- the chain from the map up to its continent
	local chain, at = { map }, map
	for _ = 1, 8 do
		local info = R.MapInfo(at)
		if not info or info.mapType == Enum.UIMapType.Continent then break end
		at = info.parentMapID
		if not at or at <= 0 then return out end
		chain[#chain + 1] = at
	end
	local cont = chain[#chain]
	local info = R.MapInfo(cont)
	if not (info and info.mapType == Enum.UIMapType.Continent) or cont == map then return out end
	local inst, ox, oy = R.MapOrigin(cont)
	local w, h = R.MapSize(cont)
	if not (inst and w and h and w > 0 and h > 0) then return out end
	for id, d in pairs(doors) do
		if d.c == inst then
			-- the continent's x runs west to east (world y falling), its y north to south (world x falling)
			local x, y = (oy - d.y) / w, (ox - d.x) / h
			local on = x >= 0 and x <= 1 and y >= 0 and y <= 1
			for i = #chain - 1, 1, -1 do
				if not on then break end
				local child, above = chain[i], chain[i + 1]
				local here = R.MapAt(above, x, y)
				local x0, x1, y0, y1 = R.MapRect(child, above)
				on = here ~= nil and here.mapID == child and x0 ~= nil and x1 > x0 and y1 > y0
				if on then x, y = (x - x0) / (x1 - x0), (y - y0) / (y1 - y0) end
			end
			if on then out[#out + 1] = { id = id, name = d.name, x = x * 1000, y = y * 1000 } end
		end
	end
	M.entranceMemo[map] = out
	return out
end
-- Endpoints are map thousandths or world yards (inst, wx, wy). A taxi chart answers a
-- particular origin; a node's discovery is a separate character-specific map observation.
function M.travelOn(map)
	local T = C.Sources.Travel()
	local data = T and T.Data or {}
	local b, who = bs.book, me()
	local mine = b.travel and b.travel[who] or {}
	local result = { legs = {}, bound = mine.bound, build = data.build, nodes = {} }
	local inst, top, left = R.MapOrigin(map)
	local w, h = R.MapSize(map)
	local function on(p)
		if not p then return end
		if p.map == map then return p end
		if inst and w and h and w > 0 and h > 0 and p.inst == inst and p.wx and p.wy then
			local x, y = (left - p.wy) / w, (top - p.wx) / h
			if x >= 0 and x <= 1 and y >= 0 and y <= 1 then return { map = map, x = x * 1000, y = y * 1000 } end
		end
	end
	local nodes, chartsByNode = {}, {}
	for _, master in pairs(b.nodes or {}) do
		local e = b.npcs[master.npc]
		local chart = e and e.flights and e.flights[who]
		local old = chart and chartsByNode[chart.node]
		if chart and chart.node and (not old or (chart.t or 0) > (old.t or 0)) then chartsByNode[chart.node] = chart end
	end
	for id, r in pairs(data.nodes or {}) do
		nodes[id] = { node = id, name = r.name, side = r.side, inst = r.c, wx = r.x, wy = r.y }
	end
	for m, charts in pairs(b.taxis or {}) do
		local chart = charts[who]
		for _, r in ipairs(chart and chart.rows or {}) do
			local n = nodes[r.node] or { node = r.node }
			nodes[r.node] = n
			if m == map then n.faction = r.faction end
			if r.known ~= nil and (not n.at or chart.t and chart.t >= n.at) then n.known, n.at = r.known, chart.t end
			if m == map and r.x and r.y then n.map, n.x, n.y = map, r.x, r.y end
		end
	end
	local live = R.TaxiNodes(map)
	for id, n in pairs(nodes) do
		if live[id] and live[id].known ~= nil then n.known, n.at, n.live = live[id].known, nil, true end
		if on(n) then result.nodes[id] = n end
	end
	local function leg(kind, a, z, evidence)
		local start, finish = on(a), on(z)
		if not (start or finish) then return end
		local row = { kind = kind, from = a, to = z, start = start, finish = finish, evidence = evidence }
		result.legs[#result.legs + 1] = row
		return row
	end
	for id, n in pairs(result.nodes) do
		local claim = {}
		for _, r in ipairs(C.Claims.Routes(id) or {}) do claim[r.to] = r end
		local chart = chartsByNode[id]
		local destinations = {}
		for to in pairs((data.flights or {})[id] or {}) do destinations[to] = true end
		for to in pairs(claim) do destinations[to] = true end
		if chart and chart.node == id then
			for _, r in ipairs(chart.rows) do if r.node ~= id then destinations[r.node] = r end end
		end
		for to, seen in pairs(destinations) do
			local dest = nodes[to] or { node = to }
			local row = leg("flight", n, dest)
			row.chart, row.chartAt = type(seen) == "table" and seen or nil, type(seen) == "table" and chart.t or nil
			local track = data.flights and data.flights[id] and data.flights[id][to]
			if row.chart and row.chart.reach ~= nil then
				if row.chart.reach == R.FlightState("Reachable") then row.usable = true
				elseif row.chart.reach == R.FlightState("Unreachable") then row.usable = false end
			end
			row.yards, row.trackSeconds = track and track.yards, track and track.seconds
			row.claim = claim[to]
			if row.claim then row.source = C.Claims.Source(row.claim.build, "flights") end
		end
	end
	local function endpoint(d) return { name = d.name, inst = d.c, wx = d.x, wy = d.y, wait = d.wait } end
	local faction = R.PlayerFaction()
	for id, tr in pairs(data.transports or {}) do
		local stops = tr.docks or tr.stops or {}
		for i, stop in ipairs(stops) do
			local dest = stops[i % #stops + 1]
			local row = leg(tr.vessel or "transport", endpoint(stop), endpoint(dest))
			if row then
				row.transport, row.side, row.shore = id, tr.side, tr.docks ~= nil
				if tr.side and faction then row.sideAllows = tr.side == "Both" or tr.side == faction end
			end
		end
	end
	for _, r in ipairs(mine) do
		leg(r.kind, r.from.node and nodes[r.from.node] or r.from, r.to, r)
	end
	if mine.bound then leg("bound", nil, mine.bound, mine.bound) end
	return result
end
-- What the map showed of itself (Book's b.taxis, b.pois, b.graveyards) and the client's own table its
-- dungeon entrances, each a section of places on it: its flight points (the client's name; its side;
-- whether this character knows it, the game's answer, else this character's read, else another's, the
-- section saying so; the master there its door), points of interest (the game's name; the map it leads
-- into, its door; the faction it belongs to), graveyards (whether one can be chosen) and dungeon
-- entrances (M.entrancesOn), values in columns
function M.placeFill(it) it.placed = M.pointsPlace(it.map, it.points) end
function M.mapSections(map)
	local out = {}
	-- each a place on the map, its spot made when its row is first painted (a zone's list holds dozens;
	-- the preview reads it then)
	local function place(key, name, r, values, go, atlas)
		local show = not go and r.x and r.y and C.Map(map) and M.openPoint or nil
		return { key = key, name = name, right = "", cols = #values > 0 and values or nil, map = map, go = go, act = show, actWords = show and "Show on map", atlas = atlas,
			points = (r.x and r.y) and { r } or nil, fill = M.placeFill }
	end
	local function section(label, rows, titles)
		if #rows == 0 then return end
		table.sort(rows, function(a, b) return a.name < b.name or (a.name == b.name and a.key < b.key) end)
		out[#out + 1] = { label = label, right = tostring(#rows), rows = rows, cols = #titles > 0 and M.columns(titles, rows) or nil }
	end
	local rows, theirs = {}, false
	local taxis, other = M.mineElseNewest(bs.book.taxis and bs.book.taxis[map])
	local live = R.TaxiNodes(map)
	for _, r in ipairs(taxis and taxis.rows or {}) do
		-- a point the list places on this map (a continent's list holds every zone's, unplaced)
		if r.x and r.y then
			local master = (bs.book.nodes and bs.book.nodes[r.node] and bs.book.nodes[r.node].npc) or C.Claims.Master(r.node)
			local known = live[r.node] and live[r.node].known
			if known == nil then
				known = r.known
				theirs = theirs or (other and known ~= nil)
			end
			rows[#rows + 1] = place("map:fl:" .. r.node, M.nodeName(r.node) or "A flight point not named", r,
				{ R.FlightFactionName(r.faction) or "", known == true and "Yes" or known == false and "No" or "" },
				master and FX.entryOf("npc:" .. master) and P.thing("npc:" .. master) or nil, "FlightMaster")
		end
	end
	section("Flight points" .. (theirs and M.ANOTHER or ""), rows, { "Side", "Known" })
	rows = {}
	local pois = bs.book.pois and bs.book.pois[map]
	for _, r in ipairs(pois and pois.rows or {}) do
		rows[#rows + 1] = place("map:poi:" .. r.poi, R.AreaPoiName(map, r.poi) or "A place the game has not named", r,
			{ r.link and zoneName(r.link) or "", r.faction and R.FactionName(r.faction) or "" },
			r.link and P.list("zone", r.link, zoneName(r.link)) or nil)
	end
	section("Points of interest", rows, { "Leads to", "Faction" })
	rows = {}
	local graves = bs.book.graveyards and bs.book.graveyards[map]
	for _, r in ipairs(graves and graves.rows or {}) do
		rows[#rows + 1] = place("map:gy:" .. r.graveyard, r.poi and R.AreaPoiName(map, r.poi) or "Graveyard", r,
			{ r.selectable == true and "Yes" or r.selectable == false and "No" or "" })
	end
	section("Graveyards", rows, { "Choosable" })
	rows = {}
	for _, d in ipairs(M.entrancesOn(map)) do
		local go = C.Claims.Instance(d.id) and P.thing("instance:" .. d.id) or nil
		rows[#rows + 1] = place("map:door:" .. d.id, d.name or "A dungeon not named", d, {}, go)
	end
	section("Dungeon entrances", rows, {})
	rows = {}
	local travel = M.travelOn(map)
	local function endpointName(p)
		if p then return p.name or p.node or (p.map and zoneName(p.map)) end
	end
	for i, leg in ipairs(travel.legs) do
		local a, z = leg.from, leg.to
		local origin, dest = endpointName(a), endpointName(z)
		local name = origin and dest and (origin .. " to " .. dest) or origin or dest or leg.transport
		local r = leg.evidence
		local seconds = r and r.seconds or leg.claim and leg.claim.seconds or leg.trackSeconds
		local status
		if leg.usable ~= nil then status = leg.usable and "Reachable" or "Unreachable" end
		if not status and z.known ~= nil then status = z.known and "Discovered" or "Undiscovered" end
		local row = place("travel:" .. i, name and (leg.kind .. " " .. name) or leg.kind, leg.start or leg.finish,
			{ status or leg.side or "", seconds and ("%g s"):format(seconds) or "" }, nil, "poi-town")
		row.travel = true
		if row.points and leg.start and leg.finish and leg.finish.x and leg.finish.y then row.points[2] = leg.finish end
		rows[#rows + 1] = row
	end
	section("Travel", rows, { "Access", "Measured" })
	return out
end
-- the quests whose log zone other players' records put on map (Claims' QuestsOn; a quest's log zone,
-- not where it is done), a row each by level then name, one of an area within the map (a subzone, a
-- dungeon) saying the area; its title the game's once the row is painted (fill: never every row's
-- asked of the server at once), till then theirs
function M.zoneQuestRows(map)
	local out = {}
	for _, z in ipairs(C.Claims.QuestsOn(map)) do
		local q, c = z.quest, C.Claims.Quest(z.quest)
		out[#out + 1] = { key = "quest:" .. q, quest = q, name = c and c.title or "A quest the game has not sent yet", atlas = ART.quest,
			right = join({ c and c.level and c.level > 0 and ("level %d"):format(c.level) or nil, z.area and (R.AreaName(z.area) or ("area %d"):format(z.area)) or nil,
				M.otherSide(c and c.side) }, "  "),
			level = c and c.level or 0, link = { quest = q }, go = P.thing("quest:" .. q), dim = true, fill = M.zoneQuestFill }
	end
	table.sort(out, function(a, b) return a.level < b.level or (a.level == b.level and (a.name < b.name or (a.name == b.name and a.key < b.key))) end)
	return out
end
function M.zoneQuestFill(it) it.name = questTitle(it.quest) or it.name end
-- a search hit's item row painted: its icon and the game's name (coloured by quality) once sent
function M.itemHitFill(it)
	local full = itemRow(it.item, "")
	it.icon = full.icon
	if full.name ~= "An item the game has not sent yet" then it.name = full.name end
	-- its first way to get it, short; only an item no record answers in the unseen slate
	it.right, it.unseen = M.itemWayShort(it.item)
end
-- the side a thing or quest is for (others' "A", "H", "AH") when it is not this character's: its name
function M.otherSide(side)
	local mine = (R.PlayerFaction() or ""):sub(1, 1)
	if not M.SIDE[side or ""] or mine == "" or side == mine then return nil end
	return M.SIDE[side]
end
-- a row for a thing other players' records name (an NPC's or object's ID): its page when the book
-- holds it (an unseen entry for one only they saw), else its name alone
function M.claimThingRow(t, right, pmap, px, py)
	local key = t.npc and ("npc:" .. t.npc) or ("object:" .. t.object)
	local e = FX.entry(t.npc and "npc" or "object", t.npc or t.object)
	if not pmap then pmap, px, py = player() end
	if e then
		local here = pmap and e.maps[pmap]
		local it = M.thingRow(e, here and pmap or nil, here and true or false, px, py)
		if right then it.right = join({ right, it.right }, "  ") end
		return it
	end
	local c = t.npc and C.Claims.Npc(t.npc) or (t.object and C.Claims.Object(t.object))
	local name = (t.npc and C.NpcNamed(t.npc) and C.NpcName(t.npc)) or (c and c.name) or (t.npc and ("Creature %d"):format(t.npc) or ("Object %d"):format(t.object))
	return { key = "c" .. key, name = name, right = right or "", dim = true, unseen = true, icon = NO_ICON }
end
-- a maker of the rows of things for one page's making (M.claimThingRow's, with right before its own
-- words): a thing several sections name (a creature in each way others' records say it drops an item
-- by) made once, each asker given its own copy; pace() before each, when the making is a job's
function M.thingRows(pace)
	local made, pmap, px, py = {}, player()
	return function(t, right)
		if pace then pace() end
		local key = t.npc and ("npc:" .. t.npc) or ("object:" .. t.object)
		local base = made[key]
		if not base then
			base = M.claimThingRow(t, nil, pmap, px, py)
			made[key] = base
		end
		local it = {}
		for k, v in pairs(base) do it[k] = v end
		if right then it.right = join({ right, it.right }, "  ") end
		return it
	end
end
-- What other players recorded of quest q (Claims.lua), each section under the label of the page's own
-- it joins (M.questSections): its levels and the quests before and after it, what it asks (each
-- objective's thing and count), what it gives, who gives and takes it where ours lack them
M.OBJ = { monster = "Kill", item = "Bring", object = "Use", gameobject = "Use", gameObject = "Use",
	talkTo = "Talk to", areaTrigger = "Reach", areaTriggerEnter = "Enter", event = "Do", reputation = "Reach", money = "Pay" }
-- Objective progress, item uses, gossip steps and observed spots for quest q (EG Link's objectives,
-- item_uses.quests and quest cache's startItemId/itemDrops), showing "used here", "counter advanced
-- here" and "event ended here" separately.
local function claimQuestObjectiveRows(q, c, qo, questFacts, questLinks, askRows, out)
	if not qo then return end
	if qo.failed and qo.failed.times > 0 then
		questFacts[#questFacts + 1] = { key = "cq:failed", kind = "fact", name = "Can fail", right = plural(qo.failed.times, "time recorded", "times recorded") }
	end
	if qo.startItem then
		questLinks[#questLinks + 1] = itemRow(qo.startItem, "starts this quest", { key = "cq:start:" .. qo.startItem })
	end
	local objItems = {}
	for _, o in ipairs(c and c.objectives or {}) do
		if o.kind == "item" and o.id then objItems[o.id] = true end
	end
	for _, d in ipairs(qo.itemDrops or {}) do
		local n = d.count and d.count > 1 and (" x%d"):format(d.count) or ""
		if not objItems[d.item] then
			askRows[#askRows + 1] = itemRow(d.item, "Drops for quest" .. n, { key = "cq:drop:" .. d.item })
		end
	end
	local actionRows, whereRows = {}, {}
	for _, g in ipairs(qo.gossip or {}) do
		local words = join({ g.option and ("option #" .. g.option) or "talk",
			g.soon > 0 and ("%dx right before progress"):format(g.soon) or nil,
			g.before > 0 and ("%dx before end"):format(g.before) or nil }, ", ")
		local r = M.claimThingRow(g.npc and { npc = g.npc } or { object = g.object }, words)
		r.key = "cq:gossip:" .. (g.npc and ("n" .. g.npc) or ("o" .. (g.object or 0))) .. ":" .. (g.option or 0)
		actionRows[#actionRows + 1] = r
	end
	for _, u in ipairs(qo.itemUses or {}) do
		local iname = itemName(u.item) or C.Claims.ItemName(u.item) or ("Item " .. u.item)
		local objParts = {}
		for _, ob in ipairs(u.objectives or {}) do
			objParts[#objParts + 1] = ("obj %d (%dx)"):format(ob.idx, ob.count)
		end
		local genericTargets = {}
		for _, tg in ipairs(u.targets or {}) do
			if tg.kind then genericTargets[#genericTargets + 1] = ("%s (%dx)"):format(tg.kind, tg.count) end
		end
		local right = join({ u.spell and R.SpellName(u.spell) or nil,
			u.progressed > 0 and ("%d/%d advanced"):format(u.progressed, u.uses) or plural(u.uses, "use", "uses"),
			#objParts > 0 and table.concat(objParts, ", ") or nil,
			#genericTargets > 0 and ("on " .. table.concat(genericTargets, ", ")) or nil }, "  ")
		actionRows[#actionRows + 1] = itemRow(u.item, right, { key = "cq:use:" .. u.item, spell = u.spell })
		for ti, tg in ipairs(u.targets or {}) do
			if tg.npc or tg.object then
				local r = M.claimThingRow(tg.npc and { npc = tg.npc } or { object = tg.object },
					("use %s (%dx)"):format(iname, tg.count))
				r.key = "cq:usetg:" .. u.item .. ":" .. ti
				actionRows[#actionRows + 1] = r
			end
		end
		for _, r in ipairs(M.placeRows("cq:usept:" .. u.item .. ":", u.points or {}, iname .. " — used here", ART.log)) do
			whereRows[#whereRows + 1] = r
		end
	end
	local tickIds = {}
	for idx in pairs(qo.ticks or {}) do tickIds[#tickIds + 1] = idx end
	table.sort(tickIds)
	for _, idx in ipairs(tickIds) do
		local t = qo.ticks[idx]
		local label = R.QuestObjective(q, idx)
			or (t.kind and ("%s %d"):format(M.OBJ[t.kind] or t.kind, t.idx))
			or ("Objective %d"):format(t.idx)
		local detail = join({ t.required and t.required > 0 and ("need " .. t.required) or nil,
			t.gains > 0 and ("%dx"):format(t.gains) or nil }, ", ")
		local name = label .. " — counter advanced here"
		local pts = M.placeRows("cq:tick:" .. idx .. ":", t.points or {}, name, ART.log)
		if #pts > 0 then
			for _, r in ipairs(pts) do
				if detail ~= "" then r.right = join({ r.right, detail }, "  ") end
				whereRows[#whereRows + 1] = r
			end
		elseif t.gains > 0 then
			whereRows[#whereRows + 1] = { key = "cq:tick:" .. idx .. ":none", name = name, right = join({ "no map spot", detail }, "  ") }
		end
	end
	if qo.completed and qo.completed.times > 0 then
		local name = ("Event ended here (%s)"):format(plural(qo.completed.times, "time", "times"))
		local pts = M.placeRows("cq:end:", qo.completed.points or {}, name, ART.ready)
		if #pts > 0 then
			for _, r in ipairs(pts) do whereRows[#whereRows + 1] = r end
		else
			whereRows[#whereRows + 1] = { key = "cq:end:none", name = "Event ended here", right = plural(qo.completed.times, "time", "times") }
		end
	end
	if #actionRows > 0 then out[#out + 1] = { label = "Actions", right = tostring(#actionRows), rows = actionRows } end
	if #whereRows > 0 then out[#out + 1] = { label = "Where", right = tostring(#whereRows), rows = whereRows } end
end
-- This character's standing with factionId (live C_Reputation, else Harvest/Character.lua's latest
-- recorded standing), formatted as words ("Friendly 3500"); nil when unknown.
function M.standingWords(factionId)
	local live = R.FactionStanding(factionId)
	if live then
		local label = live.reaction and R.StandingName(live.reaction) or nil
		return join({ label, live.standing and tostring(live.standing) or nil }, " ")
	end
	local rec = bs.book.reps and bs.book.reps[me()] and bs.book.reps[me()][factionId]
	if rec then
		local label = rec.reaction and R.StandingName(rec.reaction) or nil
		return join({ label, rec.standing and tostring(rec.standing) or nil }, " ")
	end
	return nil
end

local function claimQuestTurnInRows(ti, out)
	if not ti then return end
	if #ti.rewards > 0 then
		local gives
		for _, s in ipairs(out) do if s.label == "Gives" then gives = s break end end
		if not gives then
			gives = { label = "Gives", right = "", rows = {} }
			out[#out + 1] = gives
		end
		for i, r in ipairs(ti.rewards) do
			local fname = R.FactionName(r.faction) or ("Faction " .. r.faction)
			local val = r.amount and ("%s%d rep"):format(r.amount >= 0 and "+" or "", r.amount)
				or (r.tier and ("tier %d"):format(r.tier)) or "reputation"
			local note = r.override and ("override %d"):format(r.override) or (r.tier and ("tier %d"):format(r.tier)) or nil
			local st = M.standingWords(r.faction)
			gives.rows[#gives.rows + 1] = { key = "cq:rewrep:" .. i .. ":" .. r.faction, name = fname,
				right = join({ val, note and ("(%s)"):format(note) or nil, st and ("now " .. st) or nil }, "  "),
				atlas = "poi-town", go = P.thing("faction:" .. r.faction) }
		end
	end
	if #ti.obs > 0 then
		local prows = {}
		for _, o in ipairs(ti.obs) do
			local cond = join({
				o.level and ("lvl " .. o.level) or nil,
				o.race,
				M.SIDE[o.side or ""],
				o.legacy and "Legacy" or nil,
				o.diplomat and ("Diplomat " .. o.diplomat) or nil,
				o.maxLevel and "max level" or nil,
				o.xpDisabled and "XP off" or nil,
			}, ", ")
			local pay = join({
				o.xp and o.xp > 0 and ("%d XP"):format(o.xp) or nil,
				o.money and o.money > 0 and money(o.money) or nil,
				o.repFrom and ("rep via " .. o.repFrom) or nil,
				o.sources and o.sources > 0 and ("%d+ players"):format(o.sources) or nil,
			}, "  ")
			prows[#prows + 1] = { key = "cq:ti:" .. o.idx, name = cond ~= "" and cond or "Turn-in", right = pay }
			for ri, r in ipairs(o.rep) do
				local fname = R.FactionName(r.faction) or ("Faction " .. r.faction)
				local rwords = join({
					r.change and ("%s%d rep"):format(r.change >= 0 and "+" or "", r.change) or nil,
					r.bonus and ("+%d bonus"):format(r.bonus) or nil,
					r.to and ("to %d"):format(r.to) or nil,
				}, ", ")
				prows[#prows + 1] = { key = "cq:tirep:" .. o.idx .. ":" .. ri .. ":" .. r.faction,
					name = "  " .. fname, right = rwords, atlas = "poi-town", go = P.thing("faction:" .. r.faction) }
			end
		end
		out[#out + 1] = { label = "Turn-in payouts", right = tostring(#ti.obs), rows = prows }
	end
end

function M.claimQuestSections(q, gives, takes)
	local out = {}
	local c = C.Claims.Quest(q)
	local also = C.Claims.AlsoDone(q)
	if also then
		-- whose records, plainly: "EG Link, 2+ players" (R16 brd-1: "2 characters, 2 members, build
		-- 1.60.1.71139")
		local rows = { { key = "also:sample", note = egWords(nil, also.members) } }
		for _, id in ipairs(also.before) do
			rows[#rows + 1] = { key = "also:" .. id, name = questName(id), link = { quest = id }, go = P.thing("quest:" .. id) }
		end
		out[#out + 1] = { label = "These characters had also done", right = tostring(#also.before), rows = rows }
	end
	local qo = C.Claims.QuestObjectives(q)
	local ti = C.Claims.TurnIn(q)
	if not (c or qo or ti) then return out end
	local questFacts, questLinks = {}, {}
	if c then
		if c.level then questFacts[#questFacts + 1] = { key = "cq:level", kind = "fact", name = "Level", right = c.minLevel and c.minLevel ~= c.level and ("%d, taken from %d"):format(c.level, c.minLevel) or tostring(c.level) } end
		-- its log zone (the game's name of the area), whether it is for this character's race (when it is for
		-- some races only), its experience (the pack's, from the client's QuestXP)
		if c.zone then questFacts[#questFacts + 1] = { key = "cq:zone", kind = "fact", name = "Log zone", right = R.AreaName(c.zone) or ("Area %d"):format(c.zone) } end
		if c.races and c.races ~= "*" then
			local ours = C.Claims.ForRace(c.races, R.PlayerRace())
			questFacts[#questFacts + 1] = { key = "cq:race", kind = "fact", name = "Race", right = ours and "yours" or ours == false and "not yours" or "some races" }
		end
		if c.xp then questFacts[#questFacts + 1] = { key = "cq:xp", kind = "fact", name = "Experience", right = tostring(c.xp) } end
		if M.SIDE[c.side or ""] then questFacts[#questFacts + 1] = { key = "cq:side", kind = "fact", name = "Side", right = M.SIDE[c.side] } end
		for _, pq in ipairs(c.prev) do
			questLinks[#questLinks + 1] = { key = "cq:prev:" .. pq, name = questTitle(pq) or "A quest the game has not sent yet", right = "before it",
				atlas = ART.quest, link = { quest = pq }, go = P.thing("quest:" .. pq) }
		end
		if c.next then
			questLinks[#questLinks + 1] = { key = "cq:next", name = questTitle(c.next) or "A quest the game has not sent yet", right = "after it",
				atlas = ART.quest, link = { quest = c.next }, go = P.thing("quest:" .. c.next) }
		end
	end
	local askRows = {}
	for i, o in ipairs(c and c.objectives or {}) do
		local verb = M.OBJ[o.kind] or "Do"
		local n = o.amount and o.amount > 1 and (" x%d"):format(o.amount) or ""
		local key = "cq:obj:" .. i .. (o.objectiveId and (":" .. o.objectiveId) or "")
		if o.kind == "item" and o.id then
			askRows[#askRows + 1] = itemRow(o.id, verb .. n, { key = key, objectiveId = o.objectiveId })
		elseif (o.kind == "monster" or o.kind == "talkTo" or o.kind == "object" or o.kind == "gameobject" or o.kind == "gameObject") and o.id then
			local r = M.claimThingRow((o.kind == "monster" or o.kind == "talkTo") and { npc = o.id } or { object = o.id }, verb .. n)
			r.key, r.objectiveId = key, o.objectiveId
			askRows[#askRows + 1] = r
		else
			askRows[#askRows + 1] = { key = key, kind = "fact", name = ("%s %s"):format(verb, o.kind ~= "" and o.kind or "something"), right = n, objectiveId = o.objectiveId }
		end
	end
	claimQuestObjectiveRows(q, c, qo, questFacts, questLinks, askRows, out)
	local questRows = {}
	for _, r in ipairs(questFacts) do questRows[#questRows + 1] = r end
	for _, r in ipairs(questLinks) do questRows[#questRows + 1] = r end
	if #questRows > 0 then out[#out + 1] = { label = "Quest", right = "", rows = questRows } end
	if #askRows > 0 then out[#out + 1] = { label = "Asks", right = tostring(#askRows), rows = askRows } end
	if c then
		local rows = {}
		for _, it in ipairs(c.items) do rows[#rows + 1] = itemRow(it.item, it.count > 1 and ("x%d"):format(it.count) or "", { key = "cq:item:" .. it.item }) end
		for _, it in ipairs(c.choices) do rows[#rows + 1] = itemRow(it.item, join({ "a choice", it.count > 1 and ("x%d"):format(it.count) or nil }, "  "), { key = "cq:choice:" .. it.item }) end
		if c.money and c.money > 0 then rows[#rows + 1] = { key = "cq:money", name = "Coin", right = money(c.money), icon = COIN_ICON } end
		if #rows > 0 then out[#out + 1] = { label = "Gives", right = "", rows = rows } end
		local function others(list, ours, label)
			local have = {}
			for _, r in ipairs(ours) do if r.e then have[keyOf(r.e)] = true end end
			local rs = {}
			for _, t in ipairs(list) do
				local key = t.npc and ("npc:" .. t.npc) or ("object:" .. t.object)
				if not have[key] then
					have[key] = true
					rs[#rs + 1] = M.claimThingRow(t)
				end
			end
			table.sort(rs, byDistance)
			if #rs > 0 then out[#out + 1] = { label = label, right = tostring(#rs), rows = rs } end
		end
		others(c.givers, gives, "Given by")
		others(c.enders, takes, "Handed in at")
	end
	local hq = C.Claims.HiddenQuest(q)
	if hq then
		local function addHidden(list, label, verb)
			if #list == 0 then return end
			local target
			for _, s in ipairs(out) do if s.label == label then target = s break end end
			if not target then
				target = { label = label, right = "", rows = {} }
				out[#out + 1] = target
			end
			for _, h in ipairs(list) do
				local inst = C.Claims.Instance(h.instance)
				local iname = (inst and inst.name) or ("Instance " .. h.instance)
				target.rows[#target.rows + 1] = { key = "chidden:" .. label .. ":" .. h.instance,
					name = ("%s (NPC hidden)"):format(iname),
					right = ("%s, %s"):format(verb, plural(h.visits, "visit", "visits")),
					atlas = "poi-town", go = P.thing("instance:" .. h.instance) }
			end
			target.right = tostring(#target.rows)
		end
		addHidden(hq.offers, "Given by", "offered inside")
		addHidden(hq.takes, "Handed in at", "turned in inside")
	end
	claimQuestTurnInRows(ti, out)
	return out
end

local THRESHOLD_FALLBACK = { [0] = "Poor+", [1] = "Common+", [2] = "Uncommon+", [3] = "Rare+", [4] = "Epic+", [5] = "Legendary+" }
function M.thresholdName(q)
	if not q then return "Group loot" end
	local name = R.GameText("ITEM_QUALITY" .. q .. "_DESC")
	return name and (name .. "+") or THRESHOLD_FALLBACK[q] or ("Quality %d+"):format(q)
end

-- Connected components of an instance's encounters under EG Link's sameRun co-occurrence graph:
-- encounters fought in the same instance copy share a wing (e.g. Dire Maul, Scarlet Monastery).
local function instanceWings(encIds)
	local has, adj = {}, {}
	for _, eid in ipairs(encIds) do has[eid], adj[eid] = true, {} end
	for _, eid in ipairs(encIds) do
		local enc = C.Claims.Encounter(eid)
		for _, sr in ipairs(enc and enc.sameRun or {}) do
			if has[sr.encounter] and sr.runs > 0 then
				adj[eid][sr.encounter] = true
				adj[sr.encounter][eid] = true
			end
		end
	end
	local seen, wings = {}, {}
	for _, eid in ipairs(encIds) do
		if not seen[eid] then
			local comp, q, h = {}, { eid }, 1
			seen[eid] = true
			while h <= #q do
				local cur = q[h]
				h = h + 1
				comp[#comp + 1] = cur
				for nxt in pairs(adj[cur]) do
					if not seen[nxt] then
						seen[nxt] = true
						q[#q + 1] = nxt
					end
				end
			end
			table.sort(comp)
			wings[#wings + 1] = comp
		end
	end
	return wings
end

-- An instance's page (instance:<mapId>): outside entrance (WowCompanion_Travel), bosses grouped into
-- wings by sameRun co-occurrence, quests offered/turned in inside with NPC identity hidden, and provenance.
function M.instanceSections(mapId)
	local out = {}
	local inst = C.Claims.Instance(mapId)
	if not inst then return out end
	local T = C.Sources.Travel()
	local door = T and T.Data and T.Data.entrances and T.Data.entrances[mapId]
	if door then
		out[#out + 1] = { label = "Entrance", right = "", kind = "facts", rows = {
			{ key = "inst:door", kind = "fact", name = door.name or inst.name or ("Instance " .. mapId),
				-- a place is words or a map door, never raw world yards on a page (the player, 2026-12-11)
				right = "", atlas = "poi-town" } } }
	end
	local wings = instanceWings(inst.encounters)
	for wi, comp in ipairs(wings) do
		local rows = {}
		for _, eid in ipairs(comp) do
			local enc = C.Claims.Encounter(eid)
			local ename = M.encounterName(eid)
			local right = enc and ("%d/%d kills, %s"):format(enc.kills, enc.pulls, plural(enc.runs, "run", "runs")) or ""
			rows[#rows + 1] = { key = "inst:enc:" .. eid, name = ename, right = right, atlas = ATLAS.creature,
				go = P.thing("encounter:" .. eid) }
		end
		local label = #wings > 1 and ("Wing %d bosses"):format(wi) or "Bosses"
		out[#out + 1] = { label = label, right = tostring(#rows), rows = rows }
	end
	local qrows = {}
	for _, h in ipairs(inst.offers) do
		qrows[#qrows + 1] = { key = "inst:off:" .. h.quest, name = questName(h.quest),
			right = ("offered inside (%s)"):format(plural(h.visits, "visit", "visits")),
			atlas = ART.quest, link = { quest = h.quest }, go = P.thing("quest:" .. h.quest) }
	end
	for _, h in ipairs(inst.takes) do
		qrows[#qrows + 1] = { key = "inst:take:" .. h.quest, name = questName(h.quest),
			right = ("turned in inside (%s)"):format(plural(h.visits, "visit", "visits")),
			atlas = ART.ready, link = { quest = h.quest }, go = P.thing("quest:" .. h.quest) }
	end
	if #qrows > 0 then out[#out + 1] = { label = "Quests inside (NPC hidden)", right = tostring(#qrows), rows = qrows } end
	local hrows = { { key = "inst:src", kind = "fact", name = "Bosses and quests inside", right = egWords(inst.build, inst.sources, "encounters") },
		{ key = "inst:credits", kind = "door", name = "Credits", right = "", go = P.thing("credits:1"), icon = NOTE_ICON } }
	out[#out + 1] = { label = "How we know", right = "", rows = hrows }
	return out
end

-- A boss encounter's page (encounter:<encId>): instance link, pulls/kills/runs, difficulties, pull
-- positions, boss creatures, co-occurring encounters (sameRun wing), rolled loot by quality threshold,
-- and provenance.
function M.encounterSections(encId)
	local out = {}
	local enc = C.Claims.Encounter(encId)
	local rollKeys = C.Claims.EncounterRolls(encId)
	if not (enc or #rollKeys > 0) then return out end
	if enc then
		if enc.map then
			local inst = C.Claims.Instance(enc.map)
			out[#out + 1] = { label = "Instance", right = "", rows = {
				{ key = "enc:inst", name = (inst and inst.name) or ("Instance " .. enc.map),
					right = "", atlas = "poi-town", go = P.thing("instance:" .. enc.map) } } }
		end
		local rows = {}
		rows[#rows + 1] = { key = "enc:counts", kind = "fact", name = "Combat log runs",
			right = ("%d pulls, %d kills, %s"):format(enc.pulls, enc.kills, plural(enc.runs, "run", "runs")) }
		if #enc.difficulties > 0 then
			local ds = {}
			for _, d in ipairs(enc.difficulties) do
				local dname = R.DifficultyName(d.id) or ("Difficulty " .. d.id)
				ds[#ds + 1] = ("%s (%d)"):format(dname, d.pulls)
			end
			rows[#rows + 1] = { key = "enc:diff", kind = "fact", name = "Difficulties", right = table.concat(ds, ", ") }
		end
		if #enc.positions > 0 then
			-- where it was pulled (M.placeWords: an instance's name where no zone map of the client's
			-- holds its ground; its world yards say nothing a player can find)
			rows[#rows + 1] = { key = "enc:pos", kind = "fact", name = "Pulled", right = M.placeWords(M.pullSpots(enc)) or plural(#enc.positions, "spot", "spots") }
		end
		out[#out + 1] = { label = "Encounter", right = "", kind = "facts", rows = rows }
		if #enc.bosses > 0 then
			local brows = {}
			for _, npc in ipairs(enc.bosses) do brows[#brows + 1] = M.claimThingRow({ npc = npc }) end
			out[#out + 1] = { label = "Bosses", right = tostring(#brows), rows = brows }
		end
		if #enc.sameRun > 0 then
			local sorted = {}
			for _, sr in ipairs(enc.sameRun) do sorted[#sorted + 1] = sr end
			table.sort(sorted, function(a, b) return a.runs > b.runs or (a.runs == b.runs and a.encounter < b.encounter) end)
			local srows = {}
			for _, sr in ipairs(sorted) do
				local oname = M.encounterName(sr.encounter)
				srows[#srows + 1] = { key = "enc:same:" .. sr.encounter, name = oname,
					right = ("%d of %d runs"):format(sr.runs, enc.runs), atlas = ATLAS.creature,
					go = P.thing("encounter:" .. sr.encounter) }
			end
			out[#out + 1] = { label = "Same run (wing)", right = tostring(#srows), rows = srows }
		end
	end
	local rollSrcs = {}
	for _, rkey in ipairs(rollKeys) do
		local rl = C.Claims.Roll(rkey)
		if rl then
			local total = rl.kills + rl.unconfirmed
			local label = ("Rolled loot (%s)"):format(M.thresholdName(rl.threshold))
			local sub = rl.unconfirmed > 0
				and ("%d confirmed, %d unconfirmed"):format(rl.kills, rl.unconfirmed)
				or plural(rl.kills, "kill", "kills")
			local rrows = {}
			local items = {}
			for _, it in ipairs(rl.items) do items[#items + 1] = it end
			table.sort(items, function(a, b) return a.drops > b.drops or (a.drops == b.drops and a.item < b.item) end)
			for _, it in ipairs(items) do
				rrows[#rrows + 1] = itemRow(it.item, "", { dim = true, key = "eroll:" .. rl.threshold .. ":" .. it.item,
					cols = { total > 0 and ("%d of %d"):format(it.drops, total) or tostring(it.drops), M.each(it.drops, it.quantity) } })
			end
			if #rrows > 0 then
				out[#out + 1] = { label = label, right = sub, cols = M.columns({ "Rolled", "Each" }, rrows), rows = rrows }
			end
			rollSrcs[#rollSrcs + 1] = egWords(rl.build, rl.sources, "loot")
		end
	end
	local hrows = {}
	if enc then hrows[#hrows + 1] = { key = "enc:how", kind = "fact", name = "Kills and pulls", right = egWords(enc.build, enc.sources, "encounters") } end
	for i, rs in ipairs(rollSrcs) do hrows[#hrows + 1] = { key = "enc:rhow:" .. i, kind = "fact", name = "Loot rolls", right = rs } end
	hrows[#hrows + 1] = { key = "enc:credits", kind = "door", name = "Credits", right = "", go = P.thing("credits:1"), icon = NOTE_ICON }
	out[#out + 1] = { label = "How we know", right = "", rows = hrows }
	return out
end

-- A faction's page (faction:<id>): this character's live and Harvest-recorded standing, quests
-- paying reputation (measured turn-ins and cache rewards), and creatures paying reputation on kill.
function M.factionSections(factionId)
	local out = {}
	local srows = {}
	local live = R.FactionStanding(factionId)
	if live then
		local label = live.reaction and R.StandingName(live.reaction) or "Standing"
		local range = live.min and live.max and (" (%d / %d)"):format((live.standing or 0) - live.min, live.max - live.min) or ""
		srows[#srows + 1] = { key = "fac:live", kind = "fact", name = "Live standing",
			right = ("%s %s%s"):format(label, live.standing and tostring(live.standing) or "", range) }
	end
	local mine = bs.book.reps and bs.book.reps[me()] and bs.book.reps[me()][factionId]
	if mine then
		local label = mine.reaction and R.StandingName(mine.reaction) or "Standing"
		srows[#srows + 1] = { key = "fac:mine", kind = "fact", name = "Recorded standing",
			right = join({ label, mine.standing and tostring(mine.standing) or nil, mine.t and dayWords(mine.t) or nil }, "  ") }
	end
	if #srows > 0 then out[#out + 1] = { label = "Your standing", right = "", kind = "facts", rows = srows } end
	local fr = C.Claims.FactionRep(factionId)
	if fr then
		if #fr.quests > 0 then
			local qrows = {}
			for _, qid in ipairs(fr.quests) do
				local ti = C.Claims.TurnIn(qid)
				local obsVal, listVal
				for _, o in ipairs(ti and ti.obs or {}) do
					for _, r in ipairs(o.rep) do
						if r.faction == factionId and r.change then obsVal = r.change break end
					end
					if obsVal then break end
				end
				for _, r in ipairs(ti and ti.rewards or {}) do
					if r.faction == factionId and r.amount then listVal = r.amount break end
				end
				local right = obsVal and ("%s%d rep (observed)"):format(obsVal >= 0 and "+" or "", obsVal)
					or listVal and ("%s%d rep (listed)"):format(listVal >= 0 and "+" or "", listVal) or ""
				qrows[#qrows + 1] = { key = "fac:q:" .. qid, name = questName(qid), right = right,
					atlas = ART.quest, link = { quest = qid }, go = P.thing("quest:" .. qid) }
			end
			out[#out + 1] = { label = "Quests" .. M.EG, right = tostring(#qrows), rows = qrows }
		end
		if #fr.creatures > 0 then
			local crows = {}
			for _, nid in ipairs(fr.creatures) do
				local cp = C.Claims.CreaturePay(nid)
				local chg
				for _, r in ipairs(cp and cp.rep or {}) do
					if r.faction == factionId then chg = r.change break end
				end
				local right = chg and ("%s%d rep"):format(chg >= 0 and "+" or "", chg) or ""
				local row = M.claimThingRow({ npc = nid }, right)
				row.key = "fac:npc:" .. nid
				crows[#crows + 1] = row
			end
			out[#out + 1] = { label = "Creatures" .. M.EG, right = tostring(#crows), rows = crows }
		end
	end
	return out
end

-- a thing's key -> its entry (an NPC's or object's), item ID or quest ID
function M.thingOf(key)
	local side, id = key:match("^(%a+):(%d+)$")
	id = tonumber(id)
	if side == "npc" or side == "object" then return FX.entryOf(key), side, id end
	return nil, side, id
end
function M.thingName(key)
	local e, side, id = M.thingOf(key)
	if e then return nameOf(e) end
	if side == "item" then return R.ItemName(id) or C.Claims.ItemName(id) or "An item" end
	if side == "quest" then return questTitle(id) or "A quest" end
	if side == "instance" then
		local inst = C.Claims.Instance(id)
		return (inst and inst.name) or ("Instance " .. id)
	end
	if side == "encounter" then
		return M.encounterName(id)
	end
	if side == "faction" then return R.FactionName(id) or ("Faction " .. id) end
	if side == "recipe" then return C.Recipes[id][1] end
	if side == "credits" then return "Credits" end
	if side == "questknown" then return ("%s: how we know"):format(questTitle(id) or "A quest") end
	if M.LEVEL_SIDE[side] then
		local te = FX.entryOf(M.levelOwner(side, id))
		local named = te and nameOf(te) or "This"
		return ("%s: %s"):format(named, M.LEVEL_SIDE[side] == "loot" and "what it gives" or "how we know")
	end
	if side == "known" then return ("%s: how we know"):format(R.ItemName(id) or C.Claims.ItemName(id) or "An item") end
	if side == "learnhow" then return ("%s: how we know"):format(C.Recipes[id][1]) end
	if side == "teachers" then return ("%s: taught by"):format(C.Recipes[id][1]) end
	if M.GET_SIDE[side] then return ("%s: %s"):format(R.ItemName(id) or C.Claims.ItemName(id) or "An item", M.GET_LIST[M.GET_SIDE[side]]) end
	return "?"
end
function M.sectionsOf(key)
	local e, side, id = M.thingOf(key)
	if e then return M.sections(e) end
	if side == "item" then return M.itemSections(id) end
	if side == "quest" then return M.questSections(id) end
	if side == "instance" then return M.instanceSections(id) end
	if side == "encounter" then return M.encounterSections(id) end
	if side == "faction" then return M.factionSections(id) end
	if side == "recipe" then return M.recipeSections(id) end
	if side == "credits" then return M.creditSections() end
	if side == "questknown" then return M.questHowSections(id) end
	if M.LEVEL_SIDE[side] then
		local te = FX.entryOf(M.levelOwner(side, id))
		if not te then return {} end
		return M.LEVEL_SIDE[side] == "loot" and M.lootLevelSections(te) or M.thingHowSections(te)
	end
	if side == "known" then return M.howSections(id) end
	if side == "learnhow" then return M.recipeHowSections(id) end
	if side == "teachers" then return M.teacherSections(id) end
	if M.GET_SIDE[side] then return M.waySections(id, M.GET_SIDE[side]) end
	return {}
end

-- a thing's page's items: each section's heading over its first SHOW rows and "All n" (a door to a
-- List of the section), what it is and where in the preview
local function thingList(ent)
	local key = ent.place.key
	local out = {}
	-- (nil while what it is made of is made: the page's status says so)
	local sections = M.sectionsOf(key)
	if not sections then return out, true end
	for _, s in ipairs(sections) do
		out[#out + 1] = { heading = s.label, right = s.right, key = "head:" .. s.label, cols = s.cols, kind = s.kind }
		for i, r in ipairs(s.rows) do
			if i > SHOW and #s.rows > SHOW + 1 then
				out[#out + 1] = { key = "all:" .. s.label, kind = "door", name = ("All %d %s"):format(#s.rows, s.label:lower()), right = "",
					go = P.list("section", key .. "|" .. s.label, ("%s: %s"):format(M.thingName(key), s.label)) }
				break
			end
			if not (r.heading or r.note) then r.kind = r.kind or (s.kind == "facts" and "fact" or M.rowKind(r)) end
			out[#out + 1] = r
		end
	end
	if #out == 0 then
		local ready = itemOf(ent.place) and FX.localItemsReady() or M.known()
		if not ready then return out, true end
		out[1] = { note = "Nothing more known", key = "note" }
	end
	return out, false
end

-- all of one section of a thing
local function sectionList(ent)
	local key, label = ent.place.arg:match("^(.-)|(.*)$")
	local sections = M.sectionsOf(key)
	if not sections then return {}, true end
	for _, s in ipairs(sections) do
		if s.label == label then
			local out = { { heading = s.label, right = s.right, key = "head:" .. s.label, cols = s.cols, kind = s.kind } }
			for _, r in ipairs(s.rows) do
				if not (r.heading or r.note) then r.kind = r.kind or (s.kind == "facts" and "fact" or M.rowKind(r)) end
				out[#out + 1] = r
			end
			return out, false
		end
	end
	return { { note = "Gone", key = "note" } }, false
end

-- A profession's page, a catalog for looking things up (player/research/profession-catalog-design-
-- 2026-12-08.md): never leveling runs or earnings. The chips the player's of 2026-12-08: what was
-- made or taught in play by default, every recipe the game lists on request
M.RECIPE_CHIPS = { { key = "all", name = "Made or taught" }, { key = "catalog", name = "All recipes" } }
local function hasWords(name, q) return name ~= nil and name:lower():find(q, 1, true) ~= nil end
-- whether recipe spell answers the words q (lower case): true by its name or what it makes, else the
-- name of the material that matched (its row then says "uses X"); nil when none does. Names the game
-- or other players' records already hold, none asked for
function M.recipeMatch(spell, q)
	local r = C.Recipes[spell]
	if hasWords(r[1], q) then return true end
	local made = r[2][1]
	if made and hasWords(C.Claims.ItemName(made) or R.ItemName(made), q) then return true end
	for i = 1, #r[3], 2 do
		local name = C.Claims.ItemName(r[3][i]) or R.ItemName(r[3][i])
		if hasWords(name, q) then return name end
	end
end
-- the catalog of profession line (name its name): the search box first ("Search Leatherworking";
-- its words ent.find), then each of Blizzard's groups as a labelled run in Blizzard's order (plain
-- headings, never opened or closed; Season of Discovery's copies the last, under All recipes alone),
-- rows by the skill they need, then name. Each row its product's picture, its name, the skill at its
-- right ("?" where nothing records it), the mark where this character knows it; a row found by a
-- material says so under its name ("uses Black Dye": row.under, never a column, so every row of every
-- run lays out alike whatever its words' length). Words this chip has no match for but All recipes has:
-- one row that switches the chip. Returns the rows, how many recipes, and what circle does while
-- words are asked (clears them)
function M.professionCatalog(ent, line, name)
	local all = ent.filter == "catalog"
	local typed = ent.find or ""
	local q = typed:lower():match("^%s*(.-)%s*$")
	local clear
	if typed ~= "" then clear = function() ent.find = "" bs.draw() end end
	local target = { key = "recipes:find", get = function() return ent.find or "" end, set = function(text) ent.find = text end }
	local out = { { key = "recipes:find", name = typed ~= "" and typed or ("Search " .. name), box = true, placeholder = typed == "",
		act = function(b) FX.type(b, target) end, actWords = "Search", asked = typed ~= "", clear = clear } }
	local runs, order, n, more = {}, {}, 0, 0
	for _, spell in ipairs(C.LineRecipes[line] or {}) do
		local witnessed = M.recipeWitness(spell) ~= nil
		local hit = q == "" or M.recipeMatch(spell, q)
		local gid, group = M.recipeGroupOf(spell)
		-- Season of Discovery's copies under All recipes alone, unless one was seen made or taught
		if hit and not all and not witnessed then more = more + 1
		elseif hit then
			local run = runs[gid]
			if not run then
				run = { group = group, gid = gid, rows = {} }
				runs[gid] = run
				order[#order + 1] = run
			end
			local row = M.recipeRow(spell, "")
			row.skill = M.recipeSkill(spell)
			row.cols = { M.skillWords(spell) }
			if type(hit) == "string" then row.under = "uses " .. hit end
			row.spell = spell
			if not witnessed then row.unseen = true end
			run.rows[#run.rows + 1] = row
			n = n + 1
		end
	end
	table.sort(order, function(a, b)
		local sa, sb = a.group[3] and 1 or 0, b.group[3] and 1 or 0
		if sa ~= sb then return sa < sb end
		if a.group[2] ~= b.group[2] then return a.group[2] < b.group[2] end
		if a.group[1] ~= b.group[1] then return a.group[1] < b.group[1] end
		return a.gid < b.gid
	end)
	for i, run in ipairs(order) do
		table.sort(run.rows, function(a, b)
			if a.skill ~= b.skill then
				if not a.skill or not b.skill then return b.skill == nil end
				return a.skill < b.skill
			end
			if a.name ~= b.name then return a.name < b.name end
			return a.spell < b.spell
		end)
		-- two rows of one name in a run: each says its skill after it
		local names = {}
		for _, r in ipairs(run.rows) do names[r.name] = (names[r.name] or 0) + 1 end
		out[#out + 1] = { heading = run.group[1], right = "", key = "head:run:" .. run.gid, cols = i == 1 and { "Skill" } or nil }
		for _, r in ipairs(run.rows) do
			if names[r.name] > 1 then r.name = ("%s (%s)"):format(r.name, M.skillWords(r.spell)) end
			out[#out + 1] = r
		end
	end
	if n == 0 and q ~= "" then
		if more > 0 then
			out[#out + 1] = { key = "recipes:more", name = ("%d more in All recipes"):format(more), right = "",
				act = function() UI.setFilter("catalog") end, actWords = "All recipes" }
		else
			out[#out + 1] = { key = "recipes:none", note = ("No %s recipe matches \"%s\"."):format(name, typed) }
		end
	elseif n == 0 then
		out[#out + 1] = { key = "recipes:none", note = "Nobody has been seen making or teaching any of these yet: All recipes lists them." }
	end
	return out, n, clear
end

-- Home: the search row (cross makes it a box in place, FX.type), the doors here (with their
-- counts), the needs as tiles (the nearest's distance); while words are asked, what they match in
-- their place, under the search row. Credits is no door of Home's (each thing's Source section
-- leads there)
local function homeItems(ent)
	local pmap = player()
	local out = {}
	local typed = FX.want or FX.query
	out[1] = { key = "home:find", name = typed ~= "" and typed or "Search", box = true, placeholder = typed == "",
		act = function(b) FX.type(b) end, actWords = "Search", asked = FX.asked(), clear = FX.clear }
	if FX.asked() then return findRows(ent, out) end
	-- what Home says is known once its things are: the book (the journal read, other players' records
	-- applied) for the counts, and the places here for the distances and what is still to do; until
	-- then each value is blank, never a number or a "none" not yet known (the page's status says what
	-- it waits on, in the band)
	local known = M.known()
	FX.homeKnown = nil
	local nHere, nearest, nd, finding = 0, nil, nil, false
	local _, px, py = player()
	local todo = 0
	if known then
		-- the tiles' answers' places asked first (the places shown are found in the order asked): a
		-- few things each, their tiles told before the counts of everything here
		M.nearestAll()
		for _, e in ipairs(pmap and FX.byMap[pmap] or {}) do
			if e.maps[pmap] and B.Holds(e, "all") then
				nHere = nHere + 1
				local placed, pend = placeOf(e, pmap)
				finding = finding or pend or false
				local d = B.Distance(placed, px, py)
				if d and (not nd or d < nd) then nearest, nd = e, d end
				todo = todo + #todosOf(e, placed)
			end
		end
		FX.homeKnown = ("%s known"):format(S.Count(#FX.filed))
	end
	local placedHere = known and not finding
	-- what the preview says under this map (UI.zoneFacts)
	FX.homeFacts = placedHere and {
		{ "Things", S.Count(nHere), role = "secondary" },
		{ "Nearest", nd and yards(nd) or "--", role = "secondary", sample = S.YARD_SAMPLE },
		{ "To do", S.Count(todo), role = "secondary" },
	} or nil
	out[#out + 1] = { heading = pmap and zoneName(pmap) or "Here", key = "head:here" }
	out[#out + 1] = { key = "home:nearby", name = "Nearby", go = P.list("nearby", nil, "Nearby"), icon = [[Interface\Icons\INV_Misc_Map_01]],
		right = not known and "" or (placedHere and nearest) and ("%d   %s"):format(nHere, yards(nd)) or tostring(nHere) }
	out[#out + 1] = { key = "home:todo", name = "To do", go = P.list("todo", nil, "To do"), icon = [[Interface\Icons\INV_Misc_Note_01]], right = placedHere and tostring(todo) or "" }
	out[#out + 1] = { heading = "Everywhere", key = "head:everywhere" }
	out[#out + 1] = { key = "home:professions", name = "Professions", right = "", icon = [[Interface\Icons\Trade_Engineering]], go = P.list("recipes", nil, "Professions") }
	out[#out + 1] = { key = "home:zones", name = "Zones", go = P.list("zones", nil, "Zones"), icon = [[Interface\Icons\INV_Misc_Map02]], right = "" }
	local Mk = Src.Market()
	if Mk then
		local latest = Mk.Latest(Mk.Home())
		out[#out + 1] = { key = "home:market", name = "Market", go = P.list("market", nil, "Market"), icon = [[Interface\Icons\INV_Misc_Coin_02]],
			right = latest and MK.ago(latest.taken) or "never read" }
	end
	local D = Src.Loot()
	if D and D.Haul then
		local _, _, worth = haulList({ filter = "all" })
		local k = D.Haul("session").k or 0
		out[#out + 1] = { key = "home:haul", name = "Haul", go = P.list("haul", nil, "Haul"), icon = [[Interface\Icons\INV_Misc_Bag_08]],
			right = ("%s   %s"):format(worth ~= "" and worth or money(0), plural(k, "kill", "kills")) }
	end
	local nearestHead = { heading = "Nearest", key = "head:nearest" }
	out[#out + 1] = nearestHead
	local tiles, here = {}, 0
	-- a tile: the nearest answer here; else the nearest thing here that might answer but no record
	-- has checked ("?" and its distance; the preview names it and what would check it)
	for _, p in ipairs(FX.PICKS) do
		local best, _, all, near, unchecked, pfinding = M.nearest(p)
		-- its nearest known once the book is and its answers' places here are found
		local settled = known and not pfinding
		local sub = settled and (best or near) or nil
		local tile = { key = "pick:" .. p.key, tile = true, pick = p, name = p.short or p.name, icon = p.icon, go = P.list("pick", p.key, p.name),
			e = sub and sub.e, map = sub and sub.map, placed = sub and sub.placed,
			-- dim once known with no answer on this map (elsewhere, unchecked, none: the mock's): until
			-- then a tile is "not known yet", never "none" (visual critique r3)
			dim = settled and not sub }
		if sub and not best then tile.unchecked, tile.lead = true, "?" end
		tile.right = (not settled and "") or (sub and M.led(tile, yards(sub.dist)))
			or (all > 0 and "elsewhere") or (unchecked > 0 and "unchecked") or "--"
		if sub then here = here + 1 end
		tiles[#tiles + 1] = tile
		out[#out + 1] = tile
	end
	-- none of them on this map: said once, on the label, the tiles dim with no word each (ten
	-- tiles reading "elsewhere" were a wall of one word: the player, 2026-12-05); "unchecked" is
	-- another fact and stays on its tile
	if known and here == 0 and not finding then
		nearestHead.right = "none on this map"
		for _, tile in ipairs(tiles) do
			if tile.right == "elsewhere" then tile.right, tile.dim = "", true end
		end
	end
	return out, false
end

-- A zone can show quests and landmarks before the journal or other players' records arrive.
-- Keep the sequence of visible keys, reading their current rows and headings on every draw.
local function zoneRows(ent, items)
	local order = ent.order
	if not order or ent.reorder or order.filter ~= ent.filter then
		order = { filter = ent.filter, keys = {} }
		ent.order, ent.reorder = order, nil
	end
	local rows, heads, head = {}, {}
	for _, row in ipairs(items) do
		if row.heading then head = row
		else
			rows[row.key], heads[row.key] = row, head
		end
	end
	local out, keys, previous = {}, {}, nil
	local function append(key)
		local row = rows[key]
		if not row then return end
		local h = heads[key]
		if h and h ~= previous then
			out[#out + 1] = { key = h.key, heading = h.heading, right = h.right, cols = h.cols }
		end
		out[#out + 1] = row
		keys[#keys + 1] = key
		previous, rows[key] = h, nil
	end
	for _, key in ipairs(order.keys) do append(key) end
	for _, row in ipairs(items) do if not row.heading then append(row.key) end end
	order.keys = keys
	return out
end

-- the place's items (each list's, the thing's, Home's)
local function model(ent)
	local place = ent.place
	-- (Home's waits are said in its status line, never a list's bar: C.BookFinding draws it again)
	if place.kind == "home" then return { items = (homeItems(ent)) } end
	if place.kind == "map" then
		-- its first draw the list's rows as just drawn (the push costs no second making of them)
		local items = place.items or M.of(place.from).items
		place.items = nil
		return { items = items, map = true }
	end
	if place.kind == "thing" then
		local items, waiting = thingList(ent)
		return { items = items, waiting = waiting }
	end
	if place.kind == "chart" then return { items = {}, chart = true } end
	local set = place.set
	local items, waiting, right, claimsPending
	local chips
	if set == "nearby" or set == "zone" then
		chips = KIND_CHIPS
		local map = set == "nearby" and player() or place.arg
		if map == "none" then
			items = {}
			for _, t in ipairs({ bs.book.npcs, bs.book.objects }) do
				for _, e in pairs(t) do
					if next(e.maps) == nil and B.Holds(e, ent.filter or "all") then items[#items + 1] = M.thingRow(e, nil, false) end
				end
			end
			table.sort(items, byName)
		else
			items, waiting, claimsPending = onMap(ent, map, ent.filter or "all", set == "zone")
		end
	elseif set == "todo" then
		chips = TODO_CHIPS
		items, waiting = todoList(ent)
	elseif set == "zones" then
		items, waiting = zonesList(ent)
	elseif set == "pick" then
		if place.arg == "profession" then items, waiting = M.professionLevel(ent)
		else items, waiting = pickList(ent, FX.pick(place.arg)) end
	elseif set == "recipes" then
		items = {}
		if place.arg then
			-- the player's words of 2026-12-08: what was made or taught in play by default, every recipe
			-- the game lists on request; a catalog in Blizzard's runs (M.professionCatalog)
			chips = M.RECIPE_CHIPS
			local n, clear
			items, n, clear = M.professionCatalog(ent, place.arg, place.name or R.SkillLineName(place.arg) or "this profession")
			return { items = items, chips = chips, chip = ent.filter or "all", count = n, clear = clear }
		else
			for line, ids in pairs(C.LineRecipes) do
				local name = R.SkillLineName(line) or ("Skill " .. line)
				local confirmed = 0
				for _, spell in ipairs(ids) do if M.recipeWitness(spell) then confirmed = confirmed + 1 end end
				items[#items + 1] = { key = "line:" .. line, name = name, right = plural(confirmed, "recipe", "recipes"),
					icon = C.ProfessionIcons and C.ProfessionIcons[line] or nil, go = P.list("recipes", line, name) }
			end
			table.sort(items, byName)
		end
	elseif set == "profession" then
		items, waiting = M.professionTrainers(ent, place.arg)
	elseif set == "section" then
		items, waiting = sectionList(ent)
	elseif set == "haul" then
		chips = HAUL_CHIPS
		items, waiting, right = haulList(ent)
	elseif set == "haulhere" then
		items, waiting = haulHereList(ent)
	elseif set == "zonequests" then
		items = M.zoneQuestRows(place.arg)
	elseif set == "market" then
		chips = MK.CHIPS
		items, waiting, right = MK.list(ent)
	end
	-- what the map showed of itself (M.mapSections) and packed quests on this zone, without waiting on FX.claimWork
	if set == "zone" and type(place.arg) == "number" and (ent.filter or "all") == "all" then
		for _, s in ipairs(M.mapSections(place.arg)) do
			items[#items + 1] = { heading = s.label, right = s.right, key = "head:" .. s.label }
			for _, r in ipairs(s.rows) do items[#items + 1] = r end
		end
		-- the quests other players' records put in this zone, their first SHOW and a door to all
		local qs = M.zoneQuestRows(place.arg)
		if #qs > 0 then
			items[#items + 1] = { heading = "Quests logged here", right = tostring(#qs), key = "head:zq" }
			for i, r in ipairs(qs) do
				if i > SHOW and #qs > SHOW + 1 then
					items[#items + 1] = { key = "all:zq", name = ("All %d"):format(#qs), right = "",
						go = P.list("zonequests", place.arg, ("%s: quests"):format(zoneName(place.arg))) }
					break
				end
				items[#items + 1] = r
			end
		end
		if C.Ready() then
			-- the catches by the areas the game named where the line was cast (Loot's)
			local D = Src.Loot()
			local areas = {}
			for area, n in pairs(D and D.FishAreas and D.FishAreas(place.arg) or {}) do
				areas[#areas + 1] = { key = "fisharea:" .. area, name = R.AreaName(area) or "An area the game has not named", right = "", cols = { tostring(n) } }
			end
			if #areas > 0 then
				table.sort(areas, function(a, b) return a.name < b.name or (a.name == b.name and a.key < b.key) end)
				items[#items + 1] = { heading = "Fished at", right = "", key = "head:fisharea", cols = { "Catches" } }
				for _, r in ipairs(areas) do items[#items + 1] = r end
			end
			local head, rows = haulHere(place.arg)
			if head then
				items[#items + 1] = head
				for i, r in ipairs(rows) do
					if i > SHOW and #rows > SHOW + 1 then
						items[#items + 1] = { key = "all:haul", name = ("All %d"):format(#rows), right = "",
							go = P.list("haulhere", place.arg, ("%s: your haul"):format(zoneName(place.arg))) }
						break
					end
					items[#items + 1] = r
				end
			end
		end
	end
	items = items or {}
	if set == "zone" then items = zoneRows(ent, items) end
	-- a list whose order or headings wait on what is still arriving (the journal, a row's place never
	-- found) shows no rows until they are known, its status saying what it waits on (draw): then its
	-- order is taken once and right, and the rows it showed stay (the player, 2026-12-09: rows shown
	-- never shift or empty while data arrives; what arrives after goes after them, M.order).
	-- Zone pages draw what is ready at once and fill in claims as FX.claimWork delivers them.
	if waiting and not ent.shownRows and set ~= "zone" then
		return { items = {}, chips = chips, chip = ent.filter or "all", waiting = true, right = right }
	end
	local rows = 0
	for _, it in ipairs(items) do
		if not (it.heading or it.note) then rows = rows + 1 end
	end
	if rows > 0 then ent.shownRows = true end
	return { items = items, chips = chips, chip = ent.filter or "all", waiting = waiting,
		claimsPending = claimsPending or nil, count = rows, right = right }
end

-- a place's name, for the trail and the back prompt
function M.name(place)
	if place.kind == "home" then return "Home" end
	if place.kind == "chart" then return "Prices" end
	if place.kind == "link" then return place.name end
	if place.kind == "thing" then return M.thingName(place.key) end
	if place.kind == "map" then return "Map" end
	return place.name or "List"
end

-- Going in or across (player/research/compendium-breadcrumb-audit-2026-12-08.md, rules 1 and 2, the
-- player's pick of 2026-12-08). A level is a part of the page it is opened from: a thing's level (what
-- it gives, how we know, taught by, a way's list, Credits), a section's "All n", the Prices, the Map.
local LEVEL_KEYS = { known = true, learnhow = true, teachers = true, questknown = true, credits = true }
function M.isLevel(place)
	if place.kind == "chart" or place.kind == "map" then return true end
	if place.kind == "list" then return place.set == "section" end
	if place.kind ~= "thing" then return false end
	local side = place.key:match("^(%a+):")
	return side ~= nil and (LEVEL_KEYS[side] or M.LEVEL_SIDE[side] or M.GET_SIDE[side]) ~= nil
end
-- a place's own path, its parents from Home (not itself): a zone's Home > Zones, its quests' and
-- haul's Home > Zones > the zone, a profession's line Home > Professions, its trainers Home >
-- Profession trainers, Home's doors and a record Home alone (no parent is invented)
function M.pathOf(place)
	local home = P.home()
	if place.kind == "home" then return {} end
	if place.kind == "list" then
		local zones = P.list("zones", nil, "Zones")
		if place.set == "zone" then return { home, zones } end
		if place.set == "zonequests" or place.set == "haulhere" then
			return { home, zones, P.list("zone", place.arg, zoneName(place.arg)) }
		end
		if place.set == "recipes" and place.arg then return { home, P.list("recipes", nil, "Professions") } end
		if place.set == "profession" then
			local pick = FX.pick("profession")
			return { home, P.list("pick", "profession", pick and pick.name or "Profession trainers") }
		end
	end
	return { home }
end
-- a door from the page shown to a place: "in" (the trail grows) from Home, to a level of the page,
-- from a List (not a section's) to a row of it, from a Map of a List to its pins, and to a List from
-- its own parent; else "across" (a new trail at the place's own path)
function M.door(from, to)
	if from.kind == "home" or M.isLevel(to) then return "in" end
	if to.kind == "list" then
		local path = M.pathOf(to)
		return path[#path] and path[#path].id == from.id and "in" or "across"
	end
	local list = from.kind == "map" and from.from and from.from.place or from
	if list.kind == "home" or (list.kind == "list" and not M.isLevel(list)) then return "in" end
	return "across"
end


function M.rowsOf(e)
	local ent = nav:Top()
	local place = ent.place
	local pmap, px, py = player()
	local filter = ent.filter or "all"
	local out = {}
	if place.set == "nearby" or place.set == "zone" then
		local map = place.set == "nearby" and pmap or place.arg
		if map and e.maps[map] and B.Holds(e, filter) then
			local it = M.thingRow(e, map, map == pmap, px, py)
			out[it.key] = it
		end
	elseif place.set == "pick" then
		local it = M.pickRow(e, FX.pick(place.arg), pmap, px, py)
		if it then out[it.key] = it end
	elseif place.set == "todo" then
		if pmap and e.maps[pmap] and B.Holds(e, "all") then
			local base = M.thingRow(e, pmap, true, px, py)
			local by = {}
			for _, td in ipairs(todosOf(e, base.placed)) do
				by[td.key] = by[td.key] or {}
				table.insert(by[td.key], td)
			end
			for sec, list in pairs(by) do
				if filter == "all" or filter == sec then
					local it = M.thingRow(e, pmap, true, px, py, ":" .. sec)
					it.todo, it.todoWords = sec, list
					out[it.key] = it
				end
			end
		end
	else
		return nil
	end
	return out
end
-- Preview ------------------------------------------------------------------------------------
-- The preview's map: the art, the pins and the player's arrow; the camera eases (E): cur, the
-- framing shown, approaches target, the one laid last, each frame by 1 - e^(-dt / EASE) of the way
-- (frame-rate independent; within half a pixel it snaps and its frame stops running), the centre in
-- yards and the scale in its logarithm; a new selection only moves the target. Another map is shown
-- at once, its art fading in (FADE). A framing: { map, m, layer, VW, VH, cx, cy, px }.

function M.openPoint(b)
	local it = b and b.item
	if it and it.placed then UI.openSubjectMap(it.map, it) end
end


local views = {}
function M.of(ent)
	local kind = ent.place.set or ent.place.kind
	if not views[kind] then views[kind] = WC.Perf.Wrap("Compendium model: " .. kind, model) end
	return views[kind](ent)
end

bs.entryAtlas = entryAtlas
bs.onMap = onMap
C.BookM = M
M.SERVICE = SERVICE
