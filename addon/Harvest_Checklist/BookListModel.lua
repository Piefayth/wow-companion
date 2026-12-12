-- Home, search results, held list order and page composition.
local C = HarvestChecklist
local Src, B, R, S = C.Sources, C.Book, C.Game, WC.Style
local Fmt, FX, Store, MK = C.BookFormat, C.BookIndex, C.BookStore, C.BookMarket
local P, Loot, Recipe, Item = C.BookPlaces, C.BookLootModel, C.BookRecipeModel, C.BookItemModel
local Zone, Entity, Spell = C.BookZoneModel, C.BookEntityModel, C.BookSpellModel
local L = Store.loading
local best, zoneName, player, yards, money = Fmt.best, Fmt.zoneName, Fmt.player, Fmt.yards, Fmt.money
local join, plural, todosOf, TRAINER, COIN_ICON = Fmt.join, Fmt.plural, Fmt.todosOf, Fmt.TRAINER, Fmt.COIN_ICON
local placeOf = Store.placeOf
local itemRow, byDistance, byName = P.itemRow, P.byDistance, P.byName
local itemOf = Item.itemOf
local List = WC.Kept("HarvestChecklist/BookListModel")
C.BookListModel = List

local SHOW = 5          -- a thing's section shows this many rows, then "All n"
local NEAR = 100        -- Nearby's first heading: within this many yards
-- The held order of a list (the design, section 5: sorted when entered and when popped back to;
-- while looked at, rows never move under the cursor; a thing new to the list goes after those
-- held; put right once when what it waits on has arrived, the cursor staying on its thing): ent's
-- order, taken anew when it has none, when it was popped back to (ent.reorder), or when it was taken
-- before everything arrived and now it has (settled). groupOf(item) -> the item's heading's key,
-- fixed when the order is taken. Returns the items in order, each under its group.
local function orderRows(ent, items, before, groupOf, settled)
	local o = ent and ent.order
	if not o or ent.reorder or (not o.settled and settled) or o.sig ~= ent.filter then
		if before then table.sort(items, before) end
		o = { group = {}, rank = {}, n = #items, held = #items, settled = settled }
		for i, it in ipairs(items) do
			o.rank[it.key], o.group[it.key] = i, groupOf(it)
		end
		if not ent then return o end
		o.sig = ent.filter
		ent.order, ent.reorder = o, nil
	else
		local fresh = {}
		for _, it in ipairs(items) do
			if not o.rank[it.key] then fresh[#fresh + 1] = it end
		end
		if #fresh > 0 then
			local rank, group = {}, {}
			for k, v in pairs(o.rank) do rank[k], group[k] = v, o.group[k] end
			o = { rank = rank, group = group, sig = o.sig, n = o.n, held = o.held, settled = o.settled }
			ent.order = o
		end
		if before then table.sort(fresh, before) end
		for _, it in ipairs(fresh) do
			o.n = o.n + 1
			o.rank[it.key] = o.n
			o.group[it.key] = groupOf(it)
		end
		table.sort(items, function(a, b) return o.rank[a.key] < o.rank[b.key] end)
	end
	return o
end

-- items under their headings: groups { { key, name } } in order (a group none holds: no heading;
-- a group's name nil: its rows with no heading)
local function grouped(items, o, groups)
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
		if e.maps[map] and B.Holds(e, filter) then items[#items + 1] = P.thingRow(e, map, here, px, py) end
	end
	local claimsPending = not FX.claimsDone
	local pending = not FX.localItemsReady() or (not isZone and claimsPending)
	-- The zone holds its complete list, including the sections following these map rows.
	if isZone then ent = nil end
	for _, it in ipairs(items) do pending = pending or it.pending end
	-- none: said, never a blank well (Nearby in a battleground was an empty page)
	if #items == 0 and not pending and not (isZone and claimsPending) then
		return { { note = "None seen", key = "note" } }, false, false
	end
	if here then
		local o = orderRows(ent, items, byDistance, function(it)
			if it.dist == nil then return "none" end
			return it.dist <= NEAR and "near" or "far"
		end, not pending)
		return grouped(items, o, { { key = "near", name = ("Within %d yd"):format(NEAR) }, { key = "far", name = "Farther" },
			{ key = "none", name = "Spot not known" } }), pending, isZone and claimsPending or false
	end
	-- another map: a part of it the game names at the thing's place, else the zone's own
	local o = orderRows(ent, items, byName, function(it)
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
	return grouped(items, o, groups), pending, isZone and claimsPending or false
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
		rows[#rows + 1] = P.itemRow(x.id, join("  ", ("x%d"):format(x.q), x.worth > 0 and money(x.worth) or nil), { whyLines = {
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
List.haulList = haulList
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
			local tb = Fmt.thingBase(e)
			local base = P.thingRow(e, pmap, true, px, py, nil, tb)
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
			local when, on = Fmt.during(e)
			for _, sec in ipairs(secs) do
				if filter == "all" or filter == sec then
					local it = P.thingRow(e, pmap, true, px, py, ":" .. sec, tb)
					it.todo, it.todoWords = sec, by[sec]
					if when and not on then
						it.right = "only during " .. when
						it.distance = nil
					end
					items[#items + 1] = it
				end
			end
		end
	end
	local pending = not Store.known()
	for _, it in ipairs(items) do pending = pending or it.pending end
	local o = orderRows(ent, items, byDistance, function(it) return it.todo end, not pending)
	local groups = {}
	for _, t in ipairs(B.TODO) do groups[#groups + 1] = { key = t.key, name = filter == "all" and t.name or nil } end
	return grouped(items, o, groups), pending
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
	if not (Store.known() and FX.zonesCaught) then return {}, true end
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
	local o = orderRows(ent, items, function(a, b)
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
	return grouped(items, o, groups), false
end

-- e's row in need p's list, nil when it neither answers nor is unchecked: an unchecked one's row
-- leads with what would check it ("open its shop", its lead: kept before the distance as the
-- player walks) and its preview says what that would tell
function List.pickRow(e, p, pmap, px, py)
	local a = FX.answers(e, p)
	if a == "no" then return nil end
	local here = pmap and e.maps[pmap]
	local it = P.thingRow(e, here and pmap or nil, here and true or false, px, py)
	it.elsewhere = not here
	if a == "unchecked" then
		local f = B.FACTS[p.fact]
		it.unchecked, it.lead = true, f.check:lower()
		it.right = List.led(it, it.right)
		it.why = ("? %s"):format(f.check)
	end
	return it
end
-- a row's words with its lead (List.pickRow's) before them
function List.led(it, words)
	if it.prefix then return join("  ", it.prefix, words) end
	if it.suffix then return join(", ", words, it.suffix) end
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
	for _, t in ipairs({ Store.catalogue.npcs, Store.catalogue.objects }) do
		for _, e in pairs(t) do
			items[#items + 1] = List.pickRow(e, p, pmap, px, py)
		end
	end
	local pending = not Store.known()
	for _, it in ipairs(items) do pending = pending or (not it.elsewhere and it.pending) end
	local o = orderRows(ent, items, function(a, b)
		local ga, gb = PICK_RANK[pickGroup(a)], PICK_RANK[pickGroup(b)]
		if ga ~= gb then return ga < gb end
		if a.elsewhere and a.right ~= b.right then return a.right < b.right end
		return byDistance(a, b)
	end, pickGroup, not pending)
	return grouped(items, o, PICK_GROUPS), pending
end

-- Home's Profession trainers, a level (the player, 2026-12-05: a trainer of fishing was found by
-- nothing): each profession some profession trainer teaches, by the game's name of its line (read
-- now: a line the game does not name has no row), a door to its trainers; then the trainers whose
-- kind no record said, profession trainers whose lessons none of us read, and trainers of another kind
-- one of whose lessons is a profession's spell (a kind misread never hides a real trainer: Slagg,
-- kind 0, teaching Cooking), nearest first, each saying what would tell
function List.professionLevel(ent)
	local pmap, px, py = player()
	local count, unchecked = {}, {}
	for _, e in pairs(Store.catalogue.npcs) do
		if B.Holds(e, "trainer") then
			local kind, any = FX.trainerKind(e), false
			for line in pairs(FX.professionsOf(e)) do
				count[line], any = (count[line] or 0) + 1, true
			end
			if not any and (kind == nil or kind == TRAINER.profession or next(FX.lessonLines(e))) then
				local here = pmap and e.maps[pmap]
				local it = P.thingRow(e, here and pmap or nil, here and true or false, px, py)
				it.elsewhere, it.unchecked, it.lead = not here, true, "open its lessons"
				it.right = List.led(it, it.right)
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
		local o = orderRows(ent, unchecked, byDistance, function(it) return it.elsewhere and "uncheckedAway" or "unchecked" end, Store.known())
		for _, it in ipairs(grouped(unchecked, o, PICK_GROUPS)) do out[#out + 1] = it end
	end
	return out, not Store.known()
end
-- A profession's trainers (its skill line's; theirs saying so): here nearest first, then by zone
function List.professionTrainers(ent, line)
	local pmap, px, py = player()
	local items = {}
	for _, e in pairs(Store.catalogue.npcs) do
		local whose = FX.professionsOf(e)[line]
		if whose then
			local here = pmap and e.maps[pmap]
			local it = P.thingRow(e, here and pmap or nil, here and true or false, px, py)
			it.elsewhere = not here
			if whose == "theirs" and not e.unseen then it.suffix, it.right = "others", join(", ", it.right, "others") end
			items[#items + 1] = it
		end
	end
	local o = orderRows(ent, items, function(x, y)
		if x.elsewhere ~= y.elsewhere then return not x.elsewhere end
		if x.elsewhere and x.right ~= y.right then return x.right < y.right end
		return byDistance(x, y)
	end, function(it) return it.elsewhere and "away" or "here" end, Store.known())
	return grouped(items, o, PICK_GROUPS), not Store.known()
end

-- every need's answers in one pass over the book, kept for one draw or patch (each clears it) at
-- the player's place: Home asks each need's tile, Find each need's row, and each asked alone walked
-- every entry (ten needs, ten passes, a list per entry per pass: Home's model took 7.5 ms on average
-- in the game, 2026-12-04)
function List.nearestAll()
	local pmap, px, py = player()
	local by = {}
	for _, p in ipairs(FX.PICKS) do by[p.key] = { here = 0, all = 0, unchecked = 0 } end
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
function List.nearest(p, by)
	local r = (by or List.nearestAll())[p.key]
	return r.best, r.here, r.all, r.near, r.unchecked, r.finding
end

-- The search's matches, under Home's search row while words are asked: what they match ranked
-- (Find.lua's exact rule and order), each row saying why at its right
local function recipeHit(row)
	local spell = row.link.spell
	row.icon, row.mark, row.right = Recipe.recipeIcon(spell), Recipe.knownBy(spell), Recipe.learnShort(spell)
end
local function findRows(ent, out)
	local pmap, px, py = player()
	-- (nothing answered yet: the status in the band says what it waits on)
	if FX.query == nil or FX.query == "" then return end
	-- the whole index answered, or what of it is built so far (said in the band, and by the count)
	local whole = Store.known() and FX.built
	-- the first FX.SHOWN hits in the search's order (Store.searchWork kept them as they were scored),
	-- each a row: a first letter matched 1,232 things on the real journal; the rest are said in a
	-- line, more letters narrowing them. The order taken anew asks the search again (FX.rerank).
	local items = {}
	for _, l in ipairs(FX.top) do
		local it
		if l.spell then
			it = Spell.spec(l.spell, l.name, "Spell · #" .. l.spell)
		elseif l.recipe then
			it = { key=l.key, name=C.Recipes[l.recipe][1], link={spell=l.recipe},
				go=P.thing(l.key), resolve=recipeHit, why="recipe" }
		elseif l.item then
			-- the packs' name of it (the client's), the game's with its icon and its first way to get it
			-- once the row is painted (fill: never a hundred items asked of the server at once)
			it = { key = l.key, item = l.item, name = l.name or "An item", right = "", link = { item = l.item },
				go = P.thing(l.key), resolve = Item.itemHit, why = "item" }
		else
			it = P.thingRow(l.e, l.here and pmap or nil, l.here and true or false, px, py, nil, l.base)
			it.why = l.why or FX.why(l.e, l.hit)
		end
		it.best, it.whole, it.exact, it.away = l.best, l.whole, l.exact, l.away
		items[#items + 1] = it
	end
	if ent.query ~= FX.query then
		ent.query, ent.order = FX.query, nil
	end
	-- Store.searchWork already sorted the heap in Find.Before order.
	local o = orderRows(ent, items, nil, function() return "hits" end, whole)
	local count = plural(FX.n, "match", "matches") .. (whole and "" or " so far")
	for _, it in ipairs(grouped(items, o, { { key = "hits", name = count } })) do out[#out + 1] = it end
	if FX.n == 0 then out[#out + 1] = { note = whole and "0 matches" or "None so far", key = "note" } end
	if FX.n > #FX.top then out[#out + 1] = { note = ("%d more"):format(FX.n - #FX.top), key = "note:more" } end
end
function List.sectionsOf(key, links)
	local e, side, id = P.thingOf(key)
	if e then return Entity.sections(e) end
	if side == "spell" then return Spell.sections(id) end
	if side == "npc" then
		local rows = Spell.ofCreature(id)
		if #rows > 0 then return { { label = "Spells", rows = rows } } end
	end
	if side == "item" then return Item.itemSections(id, links) end
	if side == "quest" then return Zone.questSections(id) end
	if side == "instance" then return Zone.instanceSections(id) end
	if side == "encounter" then return Zone.encounterSections(id) end
	if side == "faction" then return Zone.factionSections(id) end
	if side == "recipe" then return Recipe.recipeSections(id) end
	if side == "credits" then return Loot.creditSections() end
	if side == "questknown" then return Zone.questHowSections(id) end
	if P.LEVEL_SIDE[side] then
		local te = Store.entryOf(P.levelOwner(side, id))
		if not te then return {} end
		return P.LEVEL_SIDE[side] == "loot" and Entity.lootLevelSections(te) or Entity.thingHowSections(te)
	end
	if side == "known" then return Item.howSections(id) end
	if side == "learnhow" then return Recipe.recipeHowSections(id) end
	if side == "teachers" then return Recipe.teacherSections(id) end
	if P.GET_SIDE[side] then return Item.waySections(id, P.GET_SIDE[side]) end
	return {}
end

-- Hydrate only the requested rows. Providers and list slots own their result.
function List.resolve(spec)
	if not spec.resolve then return spec end
	local row = {}
	for k, v in pairs(spec) do if k ~= "resolve" then row[k] = v end end
	spec.resolve(row)
	return row
end
-- a thing's page's items: each section's heading over its first SHOW rows and "All n" (a door to a
-- List of the section), what it is and where in the preview
local function thingList(ent)
	local key = ent.place.key
	local out = {}
	-- (nil while what it is made of is made: the page's status says so)
	local sections = List.sectionsOf(key, ent.links)
	if not sections then return out, true end
	for _, s in ipairs(sections) do
		out[#out + 1] = { heading = s.label, right = s.right, key = "head:" .. s.label, cols = s.cols, kind = "block" }
		for i, r in ipairs(s.rows) do
			if i > SHOW and #s.rows > SHOW + 1 then
				out[#out + 1] = { key = "all:" .. s.label, kind = "door", name = ("All %d %s"):format(#s.rows, s.label == "Cast by" and "casters" or s.label:lower()), right = "",
					go = P.list("section", key .. "|" .. s.label, ("%s: %s"):format(P.thingName(key), s.label)) }
				break
			end
			out[#out + 1] = r
		end
	end
	if #out == 0 then
		local ready = itemOf(ent.place) and FX.localItemsReady() or Store.known()
		if not ready then return out, true end
		out[1] = { note = "Nothing more known", key = "note" }
	end
	return out, false
end

-- all of one section of a thing
local function sectionList(ent)
	local key, label = ent.place.arg:match("^(.-)|(.*)$")
	local sections = List.sectionsOf(key)
	if not sections then return {}, true end
	for _, s in ipairs(sections) do
		if s.label == label then
			local out = { { heading = s.label, right = s.right, key = "head:" .. s.label, cols = s.cols, kind = "block" } }
			for _, r in ipairs(s.rows) do
				out[#out + 1] = r
			end
			return out, false
		end
	end
	return { { note = "Gone", key = "note" } }, false
end

local function homeFacts(ready, count, distance, todo)
	return {
		{ "Things", ready and S.Count(count) or "…", role = "secondary" },
		{ "Nearest", ready and (distance and yards(distance) or "--") or "…", role = "secondary", sample = S.YARD_SAMPLE },
		{ "To do", ready and S.Count(todo) or "…", role = "secondary" },
	}
end
function List.homeItems(ent)
	local pmap = player()
	local out = {}
	local typed = FX.want or FX.query
	out[1] = { key = "home:find", name = typed ~= "" and typed or "Search", kind = "field", widget = { type = "search" }, placeholder = typed == "",
		asked = FX.asked() }
	if FX.asked() then
		local result = { items = out, homeFacts = homeFacts(), order = ent.order, query = ent.query, reorder = ent.reorder }
		findRows(result, out)
		return result
	end
	-- what Home says is known once its things are: the book (the journal read, other players' records
	-- applied) for the counts, and the places here for the distances and what is still to do; until
	-- then each value is pending, never a number or a "none" not yet known (the page's status says what
	-- it waits on, in the band)
	local known = Store.known()
	local by = List.nearestAll()
	local homeKnown
	local nHere, nearest, nd, finding = 0, nil, nil, false
	local _, px, py = player()
	local todo = 0
	if known then
		-- the tiles' answers' places asked first (the places shown are found in the order asked): a
		-- few things each, their tiles told before the counts of everything here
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
		homeKnown = ("%s known"):format(S.Count(#FX.filed))
	end
	local placedHere = known and not finding
	out[#out + 1] = { heading = pmap and zoneName(pmap) or "Here", key = "head:here" }
	out[#out + 1] = { key = "home:nearby", name = "Nearby", go = P.list("nearby", nil, "Nearby"), icon = [[Interface\Icons\INV_Misc_Map_01]],
		rightSample = S.COUNT_SAMPLE .. "   " .. S.YARD_SAMPLE,
		right = not known and "" or (placedHere and nearest) and ("%d   %s"):format(nHere, yards(nd)) or tostring(nHere) }
	out[#out + 1] = { key = "home:todo", name = "To do", go = P.list("todo", nil, "To do"), icon = [[Interface\Icons\INV_Misc_Note_01]], rightSample = S.COUNT_SAMPLE, right = placedHere and tostring(todo) or "" }
	out[#out + 1] = { heading = "Everywhere", key = "head:everywhere" }
	out[#out + 1] = { key = "home:professions", name = "Professions", right = "", icon = [[Interface\Icons\Trade_Engineering]], go = P.list("recipes", nil, "Professions") }
	out[#out + 1] = { key = "home:zones", name = "Zones", go = P.list("zones", nil, "Zones"), icon = [[Interface\Icons\INV_Misc_Map02]], right = "" }
	local spells = FX.spells()
	out[#out + 1] = WC.Row.Door{ key = "home:spells", name = "Spells", go = P.spells(), icon = [[Interface\Icons\INV_Misc_Book_11]],
		right = (spells.count and S.Count(spells.count) .. "   " or "") .. C.SpellRecent.size .. " recent",
		rightSample = S.COUNT_SAMPLE .. "   " .. C.SpellRecent.limit .. " recent" }
	local Mk = Src.Market()
	if Mk then
		local latest = Mk.Latest(Mk.Home())
		out[#out + 1] = { key = "home:market", name = "Market", go = P.list("market", nil, "Market"), icon = [[Interface\Icons\INV_Misc_Coin_02]],
			rightSample = S.AGE_SAMPLE, right = latest and MK.ago(latest.taken) or "never read" }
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
		local best, _, all, near, unchecked, pfinding = List.nearest(p, by)
		-- its nearest known once the book is and its answers' places here are found
		local settled = known and not pfinding
		local sub = settled and (best or near) or nil
		local tile = { key = "pick:" .. p.key, tile = true, pick = p, name = p.short or p.name, icon = p.icon, go = P.list("pick", p.key, p.name),
			e = sub and sub.e, map = sub and sub.map, placed = sub and sub.placed,
			-- dim once known with no answer on this map (elsewhere, unchecked, none: the mock's): until
			-- then a tile is "not known yet", never "none" (visual critique r3)
			dim = settled and not sub }
		if sub and not best then tile.unchecked, tile.lead = true, "?" end
		tile.right = (not settled and "") or (sub and List.led(tile, yards(sub.dist)))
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
	return { items = out, homeKnown = homeKnown, homeFacts = homeFacts(placedHere, nHere, nd, todo) }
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
	ent.order = { filter = order.filter, keys = keys }
	return out
end

-- the place's items (each list's, the thing's, Home's)
-- Market results acquire their links and names here. Unseen items stay lazy.
function List.marketRow(id, f)
	return { key = "item:" .. id, item = id, name = "", right = "", link = { item = id },
		go = P.thing("item:" .. id), facts = f, resolve = List.marketName }
end
function List.heldRow(id, f)
	return itemRow(id, f.cheapest and money(f.cheapest) or "none up", { item = id, facts = f })
end
function List.marketName(it)
	local full = List.heldRow(it.item, it.facts)
	it.name, it.icon, it.right = full.name, full.icon, full.right
end
L.reader("market", { words = "Reading the market", pending = MK.pending, progress = MK.progress,
	work = function(ent) return MK.work(ent.place, ent.filter, List.marketRow) end })

local function model(ent)
	local place = ent.place
	if place.kind == "map" then
		-- its first draw the list's rows as just drawn (the push costs no second making of them)
		local items = place.items or List.of(place.from).items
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
			for _, t in ipairs({ Store.catalogue.npcs, Store.catalogue.objects }) do
				for _, e in pairs(t) do
					if next(e.maps) == nil and B.Holds(e, ent.filter or "all") then items[#items + 1] = P.thingRow(e, nil, false) end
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
		if place.arg == "profession" then items, waiting = List.professionLevel(ent)
		else items, waiting = pickList(ent, FX.pick(place.arg)) end
	elseif set == "spells" then
		return Spell.list(ent)
	elseif set == "recipes" then
		items = {}
		if place.arg then
			-- the player's words of 2026-12-08: what was made or taught in play by default, every recipe
			-- the game lists on request; a catalog in Blizzard's runs (Item.professionCatalog)
			chips = Item.RECIPE_CHIPS
			local n, clear
			items, n, clear = Item.professionCatalog(ent, place.arg, place.name or R.SkillLineName(place.arg) or "this profession")
			return { items = items, chips = chips, chip = ent.filter or "all", count = n, clear = clear }
		else
			for line, ids in pairs(C.LineRecipes) do
				local name = R.SkillLineName(line) or ("Skill " .. line)
				local confirmed = 0
				for _, spell in ipairs(ids) do if FX.recipeWitness(spell) then confirmed = confirmed + 1 end end
				items[#items + 1] = { key = "line:" .. line, name = name, right = plural(confirmed, "recipe", "recipes"),
					icon = C.ProfessionIcons and C.ProfessionIcons[line] or nil, go = P.list("recipes", line, name) }
			end
			table.sort(items, byName)
		end
	elseif set == "profession" then
		items, waiting = List.professionTrainers(ent, place.arg)
	elseif set == "section" then
		items, waiting = sectionList(ent)
	elseif set == "haul" then
		chips = HAUL_CHIPS
		items, waiting, right = haulList(ent)
	elseif set == "haulhere" then
		items, waiting = haulHereList(ent)
	elseif set == "zonequests" then
		items = Zone.zoneQuestRows(place.arg)
	elseif set == "market" then
		chips = MK.CHIPS
		items, waiting, right = MK.list(place, ent.filter, List.heldRow)
	end
	-- what the map showed of itself (Zone.mapSections) and packed quests on this zone, without waiting on Store.claimWork
	if set == "zone" and type(place.arg) == "number" and (ent.filter or "all") == "all" then
		for _, s in ipairs(Zone.mapSections(place.arg)) do
			items[#items + 1] = { heading = s.label, right = s.right, key = "head:" .. s.label, cols = s.cols }
			for _, r in ipairs(s.rows) do items[#items + 1] = r end
		end
		-- the quests other players' records put in this zone, their first SHOW and a door to all
		local qs = Zone.zoneQuestRows(place.arg)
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
	-- never shift or empty while data arrives; what arrives after goes after them, orderRows).
	-- Zone pages draw what is ready at once and fill in claims as Store.claimWork delivers them.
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

function List.rowsOf(ent, e)
	local place = ent.place
	local pmap, px, py = player()
	local filter = ent.filter or "all"
	local out = {}
	if place.set == "nearby" or place.set == "zone" then
		local map = place.set == "nearby" and pmap or place.arg
		if map and e.maps[map] and B.Holds(e, filter) then
			local it = P.thingRow(e, map, map == pmap, px, py)
			out[it.key] = it
		end
	elseif place.set == "pick" then
		local it = List.pickRow(e, FX.pick(place.arg), pmap, px, py)
		if it then out[it.key] = it end
	elseif place.set == "todo" then
		if pmap and e.maps[pmap] and B.Holds(e, "all") then
			local base = P.thingRow(e, pmap, true, px, py)
			local by = {}
			for _, td in ipairs(todosOf(e, base.placed)) do
				by[td.key] = by[td.key] or {}
				table.insert(by[td.key], td)
			end
			for sec, list in pairs(by) do
				if filter == "all" or filter == sec then
					local it = P.thingRow(e, pmap, true, px, py, ":" .. sec)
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
local views = {}
function List.of(ent, links)
	if ent.place.kind == "home" then return List.homeItems(ent) end
	local kind = ent.place.set or ent.place.kind
	if not views[kind] then views[kind] = WC.Perf.Wrap("Compendium model: " .. kind, model) end
	local state = { place = ent.place, filter = ent.filter, find = ent.find, links = links,
		order = ent.order, reorder = ent.reorder, shownRows = ent.shownRows }
	local result = views[kind](state)
	result.order, result.shownRows = state.order, state.shownRows
	return result
end
