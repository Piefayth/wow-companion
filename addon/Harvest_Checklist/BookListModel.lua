-- Home, search results, held list order and page composition.
local C = HarvestChecklist
local Src, B, R, S = C.Sources, C.Book, C.Game, WC.Style
local Fmt, FX, Store, MK = C.BookFormat, C.BookIndex, C.BookStore, C.BookMarket
local P, Loot, Recipe, Item = C.BookPlaces, C.BookLootModel, C.BookRecipeModel, C.BookItemModel
local Zone, Entity, Spell = C.BookZoneModel, C.BookEntityModel, C.BookSpellModel
local zoneName, player, yards, money = Fmt.zoneName, Fmt.player, Fmt.yards, Fmt.money
local join, plural, todosOf, TRAINER, COIN_ICON = Fmt.join, Fmt.plural, Fmt.todosOf, Fmt.TRAINER, Fmt.COIN_ICON
local itemRow, byDistance, byName = P.itemRow, P.byDistance, P.byName
local List = WC.Kept("HarvestChecklist/BookListModel")
C.BookListModel = List

local SHOW = 5 -- Zone links to dedicated quest and haul lists
local NEAR = 100        -- Nearby's first heading: within this many yards
-- The held order of a list, the one owner of every list's row order. The player's rule
-- (2026-12-09): the rows shown stay, in their order, while data arrives; a late row goes after
-- them or under its heading; at most one reorder, when everything has arrived.
-- A list of things placed (a zone, Nearby, the To-do lists, a service pick, Professions) shows at
-- once the rows whose order is settled, their places known (heldRank, placedRows); a row known later
-- goes after every row shown, under LATER (orderRows' late), so nothing shown ever moves. Its one
-- reorder is the next time it is entered, popped back to or shown again (ent.reorder, BookTab's
-- retake), never while it is looked at (ui-style.md: nothing moves when the value comes); a filter
-- view gone back to keeps its order. Only a search ("Matches so far") is taken before it is whole
-- and put right once, the cursor staying on its thing (settled).
-- ent's order (one per filter view, "all" when none) is taken anew when it has none, when it is
-- reordered (ent.reorder), or when it was taken unsettled and now is settled; never from an empty
-- list. groupOf(item) -> the
-- item's heading's key, fixed when the order is taken; a row new to a held order goes under
-- late(o, item, groupOf) when given, else under its own. Returns the order; the items are put in
-- it, each under its group.
local function orderRows(ent, items, before, groupOf, settled, late)
	local o = ent and ent.order
	if not o or ent.reorder or (not o.settled and settled) or o.sig ~= (ent.filter or "all") then
		if before then table.sort(items, before) end
		o = { group = {}, rank = {}, n = #items, held = #items, settled = settled }
		for i, it in ipairs(items) do
			C.Checkpoint.Pace()
			o.rank[it.key], o.group[it.key] = i, groupOf(it)
		end
		if not ent or #items == 0 then return o end
		o.sig = ent.filter or "all"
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
			o.group[it.key] = late and late(o, it, groupOf) or groupOf(it)
		end
		-- each key holds its own rank in 1..o.n: every item goes straight to its place
		local at, j = {}, 0
		for _, it in ipairs(items) do at[o.rank[it.key]] = it end
		for r = 1, o.n do
			local it = at[r]
			if it then j = j + 1 items[j] = it end
		end
	end
	return o
end

-- items under their headings: groups { { key, name } } in order (a group none holds: no heading;
-- a group's name nil: its rows with no heading); a heading counts its rows (counted)
local function grouped(items, o, groups)
	local out,by = {},{}
	for _,it in ipairs(items) do
		local group = o.group[it.key]
		local rows = by[group] or {}
		rows[#rows+1],by[group] = it,rows
	end
	for _,g in ipairs(groups) do
		local rows = by[g.key]
		if rows then
			if g.name then out[#out+1] = {heading=g.name,key="head:"..g.key,right=tostring(#rows),counted=true} end
			for _,it in ipairs(rows) do out[#out+1] = it end
		end
	end
	return out
end

-- the ranks of the rows a list holds: a row it does not hold waits to be shown until its order is
-- settled (its place known), then goes under LATER
local function heldRank(ent)
	local o = ent and ent.order
	return o and not ent.reorder and o.sig == (ent.filter or "all") and o.rank or nil
end
local LATER = { key = "later", name = "Added since" }
local function toLater() return LATER.key end
local function claimsWaiting()
	return not Store.mapsReady() and not (C.Ready() and Store.claimsFailed())
end
local function pendingRow()
	return { { key = "pending", kind = "fact", name = Fmt.PENDING, quiet = true } }
end

-- A list of the things of one map: the player's (Nearby: nearest first, under "Within 100 yd",
-- "Farther", "Spot not known") or another's (by name, a heading a part of the zone the game names
-- at each thing's place, "Not placed" last); filter: a kind (Book's B.KINDS) or "all".
-- A row shows once its place is known (orderRows' header).
local function materialize(row)
	local map,x,y = player()
	local it = P.thingRow(row.e,row.map,row.map==map,x,y)
	for k,v in pairs(it) do if k~="key" then row[k] = v end end
end
local function member(e,map,r)
	return {e=e,key=r.key,map=map,name=r.name,placed=r.placed,pending=r.pending,dist=r.dist,
		dest=WC.Row.Place(P.thing(r.key)),resolve=materialize}
end
local HERE_GROUPS = {
	{ key = "near", name = ("Within %d yd"):format(NEAR) },
	{ key = "far", name = "Farther" },
	{ key = "none", name = "Spot not known" },
	LATER,
}
local function hereGroup(it)
	if it.dist == nil then return "none" end
	return it.dist <= NEAR and "near" or "far"
end
local function onMap(ent, map, filter, isZone)
	local pmap, px, py = player()
	local here = map ~= nil and map == pmap
	local reader = not isZone and here and ent and Store.reader()
	local held = reader and not ent.reorder and reader.nearby
	if held and held.map == map and held.x == px and held.y == py and held.filter == filter then
		ent.order = held.order
	end
	-- a row waits until its place, and so its heading, is known
	local rank = heldRank(ent)
	local items, pending = {}, false
	for _, e in ipairs(FX.forMap(map) or {}) do
		C.Checkpoint.Pace()
		if e.maps[map] and B.Holds(e, filter) then
			local row = Store.localRow(e, map, px, py)
			if not row.pending or rank and rank[row.key] then
				items[#items + 1] = member(e, map, row)
			else
				pending = true
			end
		end
	end
	local claimsPending = not map or claimsWaiting()
	pending = claimsPending or pending
	if #items == 0 then
		if pending then return items, true, claimsPending end
		return { { note = "None seen", key = "note" } }, false, false
	end
	if isZone then ent = nil end
	if here then
		local o = orderRows(ent, items, byDistance, hereGroup, true, toLater)
		if reader and reader.request and reader.request.current() then
			reader.nearby = { map = map, x = px, y = py, filter = filter, order = o }
		end
		return grouped(items, o, HERE_GROUPS), pending, claimsPending
	end
	-- another map: a part of it the game names at the thing's place, else the zone's own
	local o = orderRows(ent, items, byName, function(it)
		local p = Store.anchor(it.placed,map)
		local m = C.Map(map)
		if not (p and m) then return "none" end
		local at = R.MapAt(map, p.x / m.w, p.y / m.h)
		return at and at.mapID ~= map and at.name or zoneName(map)
	end, true, toLater)
	local seen, groups = {}, {}
	for _, it in ipairs(items) do
		local g = o.group[it.key]
		if g ~= "none" and g ~= LATER.key and not seen[g] then
			seen[g] = true
			groups[#groups + 1] = { key = g, name = g }
		end
	end
	groups[#groups + 1] = { key = "none", name = "Not placed" }
	groups[#groups + 1] = LATER
	return grouped(items, o, groups), pending, claimsPending
end

-- The Haul (the window design, 2.5): what play gave, this session or all time (Loot's tallies,
-- WC.LootData.Haul), a run a way it came (kills, gathering, fishing, containers), an item a row,
local HAUL_CHIPS = { { key = "all", name = "This session" }, { key = "ever", name = "All time" } }
local RUN_NAME = { kill = "From kills", gather = "Gathered", fish = "Fished", open = "Opened",
	skin = "Skinned", mine = "Mined", herb = "Herbalism", pick = "Pickpocketed" }
local function haulRows(t, out, sum)
	local drops, subtotal, missing = Src.Loot().Drops(t.i, 1)
	if (t.c or 0) > 0 then
		out[#out+1] = { key = t.key .. ":coin", name = "Coin received", icon = COIN_ICON, right = money(t.c) }
		sum.coin = (sum.coin or 0) + t.c
		subtotal = (subtotal or 0) + t.c
	end
	if subtotal then sum.known = (sum.known or 0) + subtotal end
	sum.missing = sum.missing + missing
	for _, x in ipairs(drops) do
		C.Checkpoint.Pace()
		local vendor = x.basis == "vendor"
		local why = vendor and "Vendor value" or x.basis and join(" · ", x.basis, "After auction cut", x.at and MK.ago(x.at))
		if x.worth then
			local k = vendor and "vendor" or "auction"
			sum[k] = (sum[k] or 0) + x.worth
		end
		local row = P.itemRow(x.id, ("x%d   %s"):format(x.q, x.worth and money(x.worth) or "Unpriced"),
			{ whyLines = { why or "No price known" } })
		row.key = t.key .. ":" .. row.key
		out[#out+1] = row
	end
end
local function appraisal(sum, rows)
	if sum.missing > 0 then
		table.insert(rows, 1, { key = "haul:missing", note = ("%d unpriced"):format(sum.missing) })
	end
	return sum.known and money(sum.known) or ""
end
local function haulList(ent)
	local D = Src.Loot()
	if not (D and D.Haul) then return { { note = "Tallies not loaded", key = "note" } }, false, "" end
	if not C.Ready() then return pendingRow(), true, "" end
	local scope = (ent.filter or "all") == "all" and "session" or "all"
	local out, sum = {}, { missing = 0 }
	for _, r in ipairs(D.Haul(scope).runs) do
		if next(r.i) or r.c > 0 then
			local key, group = r.key:gsub("^party:", "")
			out[#out+1] = { heading = RUN_NAME[key] .. (group > 0 and " · group" or ""),
				right = plural(r.n, "window", "windows"), key = "head:" .. r.key }
			haulRows(r, out, sum)
		end
	end
	if #out == 0 then out[1] = { note = scope == "session" and "Nothing yet this session." or "Nothing on record yet.", key = "note" } end
	if sum.auction or sum.vendor then
		out[#out+1] = { key = "basis", note = join(" · ", sum.coin and "Received " .. money(sum.coin),
			sum.vendor and "Vendor value " .. money(sum.vendor), sum.auction and "If sold after cut " .. money(sum.auction)) }
	end
	return out, false, appraisal(sum, out)
end
List.haulList = haulList
local function haulHere(map)
	local D = Src.Loot()
	local t = D and D.HaulHere and D.HaulHere(map)
	if not t or not next(t.i) and t.c == 0 then return nil end
	local rows, sum = {}, { missing = 0 }
	haulRows(t, rows, sum)
	local count = #rows
	return { heading = "Your haul here", right = appraisal(sum, rows), key = "head:haul" }, rows, count
end
local function haulHereList(ent)
	if not C.Ready() then return pendingRow(), true end
	local head, rows = haulHere(ent.place.arg)
	if not head then return { { note = "Gone", key = "note" } }, false end
	local out = { head }
	for _, r in ipairs(rows) do out[#out + 1] = r end
	return out, false
end

-- the chips of Nearby and a zone (B.KINDS), task lists
local KIND_CHIPS = { { key = "all", name = "All" } }
for _, k in ipairs(B.KINDS) do KIND_CHIPS[#KIND_CHIPS + 1] = { key = k.key, name = k.name } end
local taskChips = {}
for set, tasks in pairs(B.TASKS) do
	local chips = { { key = "all", name = "All" } }
	for _, t in ipairs(tasks) do chips[#chips+1] = t end
	taskChips[set] = chips
end

local function tasks(ent,e,map,x,y,items)
	local set,filter = ent.place.set,ent.filter or "all"
	if not (map and e.maps[map] and B.Holds(e,"all") and (set=="recording" or B.QuestsAt(e))) then return end
	local base,by = Store.localRow(e,map,x,y),{}
	for _,td in ipairs(todosOf(e,base.placed,set)) do
		if filter=="all" or filter==td.key then
			local it = by[td.key]
			if not it then
				it = member(e,map,base)
				it.key,it.todo,it.todoWords = it.key..":"..td.key,td.key,{}
				by[td.key],items[#items+1] = it,it
			end
			table.insert(it.todoWords,td)
		end
	end
end
local function todoList(ent)
	local pmap, px, py = player()
	local filter = ent.filter or "all"
	local items = {}
	for _,e in ipairs(pmap and FX.forMap(pmap) or {}) do tasks(ent,e,pmap,px,py,items) end
	local pending, rank, shown = claimsWaiting(), heldRank(ent), {}
	for _, it in ipairs(items) do
		if it.pending ~= true or rank and rank[it.key] then shown[#shown + 1] = it else pending = true end
	end
	local o = orderRows(ent, shown, byDistance, function(it) return it.todo end, true, toLater)
	local groups = {}
	for _, t in ipairs(B.TASKS[ent.place.set]) do groups[#groups + 1] = { key = t.key, name = filter == "all" and t.name or nil } end
	groups[#groups + 1] = LATER
	return grouped(shown, o, groups), pending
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
	if claimsWaiting() or not FX.isZonesCaught() then
		return pendingRow(), true
	end
	local pmap = player()
	local counts = FX.zoneCounts(Store.entryOf)
	local none = counts.none
	local items = {}
	for map, n in pairs(counts.n) do
		local cid, cname = continentOf(map)
		items[#items + 1] = { key = "zone:" .. map, zone = map, name = zoneName(map), right = tostring(n), dest = WC.Row.Place(P.list("zone", map, zoneName(map))),
			map = map, mark = counts.marks[map] > 0, continent = cname or "Elsewhere", cid = cid or 0, n = n, here = map == pmap, atlas = "poi-town" }
	end
	if none > 0 then
		items[#items + 1] = { key = "zone:none", none = true, name = "Place not recorded", right = tostring(none), dest = WC.Row.Place(P.list("zone", "none", "Place not recorded")),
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

-- Keep unchecked services and their leads in step with Home's tally.
function List.pickRow(e, p, pmap, px, py)
	local a = FX.answers(e, p)
	if a == "no" and e.npc and FX.serviceHints(e, C.Claims.BaselineNpc(e.npc))[p.key] then a = "reference" end
	if a == "no" then return nil end
	local here = Store.located(e,pmap)
	local it = P.thingRow(e, here and pmap, here, px, py, p.key)
	it.service = p.key
	if a == "reference" then it.relation = "baseline_unverified" end
	it.elsewhere = not here
	if a == "unchecked" then
		local check = FX.check(p)
		it.unchecked, it.lead = true, check:lower()
		it.right = List.led(it, it.right)
		it.why = ("? %s"):format(check)
	end
	return it
end
-- a row's words with its lead (List.pickRow's) before them
function List.led(it, words)
	if it.prefix then return join("  ", it.prefix, words) end
	if not it.lead then return words end
	if it.tile then return it.lead .. " " .. words end
	return (words and words ~= "") and (it.lead .. ", " .. words) or it.lead
end

-- A need's answers (FX.PICKS): here nearest first, then in other zones by zone and name; then, for
-- a need on a fact older records lack, the things of its kind no record has checked, nearest
-- first, each saying what would check it (never an empty list while some could answer)
local PICK_GROUPS = { { key = "here", name = "Here" }, { key = "away", name = "In other zones" },
	{ key = "unchecked", name = "Not checked yet" }, { key = "uncheckedAway", name = "Not checked yet, in other zones" }, LATER }
-- the rows of a pick shown now: each here whose place is known, or held already; pending says one waits
local function placedRows(ent, items, pending)
	local rank, shown = heldRank(ent), {}
	for _, it in ipairs(items) do
		if it.elsewhere or it.pending ~= true or rank and rank[it.key] then shown[#shown + 1] = it else pending = true end
	end
	return shown, pending
end
local function pickGroup(it)
	if it.unchecked then return it.elsewhere and "uncheckedAway" or "unchecked" end
	return it.elsewhere and "away" or "here"
end
local PICK_RANK = { here = 1, away = 2, unchecked = 3, uncheckedAway = 4 }
local function pickList(ent, p)
	local pmap, px, py = player()
	local items = {}
	for _,e in ipairs(Store.serviceList(p.key)) do
		items[#items+1] = List.pickRow(e,p,pmap,px,py)
	end
	local shown, pending = placedRows(ent, items, claimsWaiting())
	local o = orderRows(ent, shown, function(a, b)
		local ga, gb = PICK_RANK[pickGroup(a)], PICK_RANK[pickGroup(b)]
		if ga ~= gb then return ga < gb end
		if a.elsewhere and a.right ~= b.right then return a.right < b.right end
		return byDistance(a, b)
	end, pickGroup, true, toLater)
	return grouped(shown, o, PICK_GROUPS), pending
end

-- Home's Profession trainers, a level (the player, 2026-12-05: a trainer of fishing was found by
-- nothing): each profession some profession trainer teaches, by the game's name of its line (read
-- now: a line the game does not name has no row), a door to its trainers; then the trainers whose
-- kind no record said, profession trainers whose lessons none of us read, and trainers of another kind
-- one of whose lessons is a profession's spell (a kind misread never hides a real trainer: Slagg,
-- kind 0, teaching Cooking), nearest first, each saying what would tell
local PROFESSION_GROUPS = { { key = "lines" }, PICK_GROUPS[3], PICK_GROUPS[4], LATER }
function List.professionLevel(ent)
	local pmap, px, py = player()
	local count, rows = {}, {}
	for _, e in ipairs(Store.serviceList("trainer")) do
		if B.Holds(e, "trainer") or FX.serviceHints(e, C.Claims.BaselineNpc(e.npc)).trainer then
			local kind, any = FX.trainerKind(e), false
			for line in pairs(FX.professionsOf(e)) do
				count[line], any = (count[line] or 0) + 1, true
			end
			if not any and (kind == nil or kind == TRAINER.profession or next(FX.lessonLines(e))) then
				local here = Store.located(e,pmap)
				local it = P.thingRow(e, here and pmap, here, px, py)
				it.elsewhere, it.unchecked, it.lead = not here, true, "open its lessons"
				it.right = List.led(it, it.right)
				rows[#rows + 1] = it
			end
		end
	end
	for line, n in pairs(count) do
		local name = R.SkillLineName(line)
		if name then
			rows[#rows + 1] = { key = "prof:" .. line, line = line, name = name, right = plural(n, "trainer", "trainers"), atlas = "Profession",
				dest = WC.Row.Place(P.list("profession", line, ("%s trainers"):format(name))) }
		end
	end
	local shown, pending = placedRows(ent, rows, claimsWaiting())
	local o = orderRows(ent, shown, function(x, y)
		if (x.line ~= nil) ~= (y.line ~= nil) then return x.line ~= nil end
		if x.line then return x.name < y.name or (x.name == y.name and x.key < y.key) end
		return byDistance(x, y)
	end, function(it) return it.line and "lines" or it.elsewhere and "uncheckedAway" or "unchecked" end, true, toLater)
	return grouped(shown, o, PROFESSION_GROUPS), pending
end
-- A profession's trainers by skill line, nearest first, then by zone.
function List.professionTrainers(ent, line)
	local pmap, px, py = player()
	local items = {}
	for _, e in ipairs(Store.serviceList("trainer")) do
		if FX.professionsOf(e)[line] then
			local here = Store.located(e,pmap)
			local it = P.thingRow(e, here and pmap, here, px, py)
			it.service, it.elsewhere = "trainer", not here
			items[#items + 1] = it
		end
	end
	local shown, pending = placedRows(ent, items, claimsWaiting())
	local o = orderRows(ent, shown, function(x, y)
		if x.elsewhere ~= y.elsewhere then return not x.elsewhere end
		if x.elsewhere and x.right ~= y.right then return x.right < y.right end
		return byDistance(x, y)
	end, function(it) return it.elsewhere and "away" or "here" end, true, toLater)
	return grouped(shown, o, PICK_GROUPS), pending
end

-- Keep one map's candidates, including the entries that own their solved
-- claims. Position changes only affect the ranking of those candidates.
local services
local function entityRev(e)
	return B.EntityRev(e.npc and "npc" or "object", e.npc or e.object)
end
local function include(s, e)
	local dep = s.entities[e]
	if not dep then
		dep = {rev=entityRev(e), claims=e.claims, pos=e.positionRev}
		s.entities[e] = dep
	end
	return dep
end
local function current(s, map)
	local mine, shipped = C.Fused.Packs()
	if not s or s.map ~= map or s.gen ~= B.Gen() or s.pack ~= C.Claims.Generation()
		or s.mine ~= mine or s.shipped ~= shipped
		or s.facts ~= C.Facts() or s.names ~= C.NpcChangeRevision() or s.members ~= FX.mapRevision(map)
		or s.geometry ~= C.Map(map) or s.art ~= R.MapArtID(map) or s.faction ~= R.PlayerFaction() then return false end
	for e, dep in pairs(s.entities) do
		if dep.rev ~= entityRev(e) or dep.claims ~= e.claims or dep.pos ~= e.positionRev then return false end
		if dep.evidence and dep.evidence ~= C.Places.EvidenceRev(s.facts, e.npc or -e.object, map) then return false end
	end
	return true
end
local function samePicks(a,b)
	if #a ~= #b then return false end
	for i,p in ipairs(a) do if b[i] ~= p then return false end end
	return true
end
local function candidates(map, picks)
	if services and (services.all or samePicks(services.picks,picks)) and current(services, map) then return services end
	local mine, shipped = C.Fused.Packs()
	local s = {map=map, gen=B.Gen(), pack=C.Claims.Generation(), mine=mine, shipped=shipped, facts=C.Facts(),
		names=C.NpcChangeRevision(), members=FX.mapRevision(map), faction=R.PlayerFaction(),
		geometry=C.Map(map), art=R.MapArtID(map), entries=FX.forMap(map) or {},
		entities={}, hints={}, picks=picks, all=picks==FX.PICKS, givers={}}
	local ref = s.pack.reference
	local mask = FX.serviceMask(picks)
	C.Claims.Postings(ref and ref.byMap[map], function(kind, id)
		if kind ~= "npc" then return end
		local b = C.Claims.BaselineService(id, mask)
		if not (b and b.points[map]) then return end
		local e = Store.entry("npc", id)
		if not e then return end
		local dep = include(s, e)
		if Fmt.otherSide(Fmt.npcSide(e)) then return end
		local hints = FX.serviceHints(e, b)
		if next(hints) then
			if e.maps[map] then dep.evidence = C.Places.EvidenceRev(s.facts, id, map) end
			s.hints[#s.hints+1] = {e=e, keys=hints, place=Store.reference(map, b.points[map])}
		end
	end, C.Checkpoint.Pace)
	services = s
	return s
end
local function answers(s, e)
	if not s then return FX.answersOf(e) end
	local dep = include(s, e)
	if not dep.answers then
		if B.QuestsAt(e) and B.Holds(e, "all") then s.givers[#s.givers+1] = e end
		dep.answers = FX.answersOf(e, s.picks)
		if next(dep.answers) then dep.evidence = C.Places.EvidenceRev(s.facts, e.npc or -e.object, s.map) end
	end
	return dep.answers
end

-- Home and Services recommend usable stops. Both factions remain browsable.
function List.nearestAll(entries, picks)
	local pmap, x, y = player()
	picks = picks or FX.PICKS
	local s = not entries and pmap and candidates(pmap, picks)
	local by = {}
	for _,p in ipairs(picks) do
		by[p.key] = {here=0,all=0,unchecked=0}
	end
	local function note(r, slot, e, d, available)
		local was = r[slot]
		if d and (not was or d < was.dist or d == was.dist and Fmt.keyOf(e) < Fmt.keyOf(was.e)) then
			r[slot] = { e = e, dist = d, placed = available, map = pmap }
		end
	end
	-- forService already selected the usable siblings. Only standing
	-- spots compete here, never an area's nearest boundary.
	local function distance(p)
		if p and p.spots[1] then return B.Distance(p, x, y) end
	end
	local function tally(e, membership)
		local here = pmap and e.maps[pmap]
		local placed, solved, finding
		for key, a in pairs(membership) do
			local r = by[key]
			if r then
				local k = a=="yes" and "all" or "unchecked"
				r[k] = r[k]+1
				if here then
					if a == "yes" then r.here = r.here + 1 end
					if not solved then
						solved = true
						placed, finding = Store.placeOf(e,pmap)
					end
					local available = Store.forService(e,pmap,placed,key)
					local d = available and not available.reference and distance(available)
					if finding and not placed then r.finding = true end
					note(r, a == "yes" and "best" or "near", e, d, available)
				end
			end
		end
	end
	for _, e in ipairs(entries or s and s.entries or {}) do
		local membership = answers(s, e)
		if next(membership) and not Fmt.otherSide(Fmt.npcSide(e)) then tally(e,membership) end
		C.Checkpoint.Pace()
	end
	for _, hint in ipairs(s and s.hints or {}) do
		local e = hint.e
		local placed, solved
		for key in pairs(hint.keys) do
			local r = by[key]
			if r then
				if not solved then
					solved = true
					placed = e.maps[pmap] and Store.placeOf(e, pmap) or nil
				end
				local available = Store.forService(e, pmap, placed, key)
				local d = distance(available)
				if not d then available, d = hint.place, distance(hint.place) end
				note(r, "near", e, d, available)
			end
		end
		C.Checkpoint.Pace()
	end
	return by, s
end
Store.registerZoneWarm("services", function(map, warm)
	local s = candidates(map, FX.PICKS)
	for _, e in ipairs(s.entries) do
		C.Checkpoint.Pace()
		local membership = answers(s, e)
		if next(membership) and not Fmt.otherSide(Fmt.npcSide(e)) then warm(e) end
	end
	for _, hint in ipairs(s.hints) do
		C.Checkpoint.Pace()
		if hint.e.maps[map] then warm(hint.e) end
	end
end)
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
	row.icon, row.mark, row.right = Recipe.recipeIcon(spell), FX.knownBy(spell) == "you", Recipe.learnShort(spell)
end
local function hitRow(row)
	local l = row.result
	local pmap, px, py = player()
	local it
	if l.spell then
		it = Spell.spec(l.spell, l.name, "Spell · #" .. l.spell)
	elseif l.quest then
		local ref = not C.Claims.Quest(l.quest) and not Store.book.quests[l.quest]
		it = { key=l.key, name=l.name, link={quest=l.quest}, atlas=Fmt.ART.quest, unseen=ref,
			dest=WC.Row.Place(P.thing(l.key)), right="Quest" }
	elseif l.recipe then
		local recipes = Src.Professions().Recipes
		it = { key=l.key, name=recipes and recipes[l.recipe] and recipes[l.recipe][1] or ("Recipe " .. l.recipe), link={spell=l.recipe},
			dest = WC.Row.Place(P.thing(l.key)), resolve=recipeHit, why="recipe" }
	elseif l.item then
		-- Resolve only visible icons and sources.
		it = { key = l.key, item = l.item, name = l.name or "An item", right = "", link = { item = l.item },
			dest = WC.Row.Place(P.thing(l.key)), resolve = Item.itemHit, why = "item" }
	else
		it = P.thingRow(l.e, l.here and pmap or nil, l.here and true or false, px, py)
		it.why = l.why or FX.why(l.e, l.hit)
	end
	if it.resolve then it.resolve(it); it.resolve = nil end
	for k,v in pairs(it) do row[k] = v end
end
local function findRows(ent, out, search, result, prevItems)
	-- Keep the previous list visible until the new query publishes.
	if result.query == nil or result.query == "" then
		if prevItems and #prevItems > 1 then
			for i = 2, #prevItems do out[#out + 1] = prevItems[i] end
		else
			out[#out + 1] = { key = "pending", kind = "fact", name = Fmt.PENDING, quiet = true }
		end
		return
	end
	-- the whole index answered, or what of it is built so far (said in the band, and by the count)
	local whole = Store.mapsReady() and FX.isBuilt() and not result.job
	local function page(step, words)
		out[#out + 1] = WC.Row.Command { key = "page:" .. step, name = words,
			action = { words = words, fn = function() FX.page(step,search) Store.wake() end } }
	end
	if result.top.after then page(-1, "Previous results") end
	local items = {}
	for _, l in ipairs(result.top) do
		local it = {key=l.key,result=l,resolve=hitRow}
		it.best, it.whole, it.exact, it.away = l.best, l.whole, l.exact, l.away
		items[#items + 1] = it
	end
	if ent.query ~= result.query or ent.after ~= result.top.after then
		ent.query, ent.order = result.query, nil
	end
	ent.after, ent.first = result.top.after, items[1] and items[1].key
	-- Store.searchWork already sorted the heap in Find.Before order.
	local o = orderRows(ent, items, nil, function() return "hits" end, whole)
	local heading = whole and "Matches" or "Matches so far"
	for _, it in ipairs(grouped(items, o, { { key = "hits", name = heading } })) do out[#out + 1] = it end
	if result.n == 0 then
		out[#out + 1] = whole and { note = "0 matches", key = "note" }
			or { key = "pending", kind = "fact", name = Fmt.PENDING, quiet = true }
	end
	if (result.top.count or 0) > #result.top then page(1, "Next results") end
end
function List.sectionsOf(key, links, variant)
	local e, side, id = P.thingOf(key)
	if e then return Entity.sections(e) end
	if side == "spell" then return Spell.sections(id,Store.block({key=key})) end
	if side == "npc" then
		local rows = Spell.ofCreature(id)
		if #rows > 0 then return { { part = "spells", label = "Spells", rows = rows } } end
	end
	if side == "item" then return Item.itemSections(id, links, variant,Store.block({key=key})) end
	if side == "quest" then return Zone.questSections(id,Store.block({key=key})) end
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
-- Reference lists stay on the page. Layout visits only the rows it needs.
local function thingList(ent)
	local key = ent.place.key
	local out = {}
	-- (nil while what it is made of is made: the page's status says so)
	local sections = List.sectionsOf(key, ent.links, ent.place.to)
	if not sections then return pendingRow(), true end
	for _, s in ipairs(sections) do
		local part = s.part or s.way
		out[#out + 1] = WC.Row.Block { heading = s.label, part = part, right = s.right,
			key = "head:" .. (part or s.rows[1] and s.rows[1].key or #out+1), cols = s.cols }
		for _, r in ipairs(s.rows) do out[#out + 1] = r end
	end
	if #out == 0 then
		if not C.Ready() then return pendingRow(), true end
		out[1] = { note = "Nothing more known", key = "note" }
	end
	return out, false
end

local function homeFacts(state, todo)
	local ready = state == "ready"
	local value = ready and S.Count(todo) or (state == "nomap" or state == "failed") and "--" or Fmt.PENDING
	return {
		{ "To do", value, role = "secondary", dim = not ready or nil },
	}
end
local function nearestState(loading, pmap, px)
	if loading or not C.Ready() then return "loading", false, false end
	if not pmap then return "nomap", true, false end
	if not px then return "nopos", true, false end
	if Store.mapsReady() then return "ready", true, false end
	if Store.claimsFailed() then return "failed", true, "failed" end
	return "partial", false, true
end
local function nearestHeading(key, state, anyFinding, here)
	local head = { key = key, heading = (state == "partial" or state == "failed" or anyFinding) and "Nearest so far" or "Nearest" }
	if state == "nomap" then head.right = "no map known"
	elseif state == "nopos" then head.right = "position unavailable"
	elseif state == "failed" then head.right = "records incomplete"
	elseif state == "ready" and here == 0 and not anyFinding then head.right = "none on this map" end
	return head
end
-- A distance is usable as soon as it is measured, labelled partial until
-- map coverage and sibling places settle.
local function serviceRow(p, r, state, settledAll, partial, slot)
	local sub = r.best or r.near
	local settled = settledAll and not r.finding
	local rowPartial = sub and (partial or (r.finding and true)) or (partial == "failed" and "failed") or nil
	local row = {key="pick:" .. p.key, service=p.key, pick=p, name=slot and p.short or p.name, icon=FX.pickIcon(p),
		dest=WC.Row.Place(P.list("pick", p.key, p.name)), slot=slot, tile=slot and true,
		e=sub and sub.e, map=sub and sub.map, placed=sub and sub.placed,
		partial=rowPartial, noMap=state == "nomap" or nil, noPos=state == "nopos" or nil,
		quiet=slot and settled and not sub}
	if sub and not r.best then row.unchecked, row.lead = true, "?" end
	row.right = sub and List.led(row, yards(sub.dist)) or settled and "--" or Fmt.PENDING
	return row
end
local function homeField(search)
	local typed = search.want or search.query
	return { key = "home:find", name = typed ~= "" and typed or "Search", kind = "field", widget = { type = "search" }, placeholder = typed == "",
		asked = FX.asked(search) }
end
local function searchModel(ent, search, answer, prevItems)
	local result = { items = {homeField(search)}, homeFacts = ent.homeFacts or homeFacts(), after = ent.after,
		order = ent.order, query = ent.query, reorder = ent.reorder or answer.rerank }
	findRows(result, result.items, search, answer, prevItems)
	result.waiting = (answer.job ~= nil or not FX.isBuilt()) or nil
	return result
end
local function stageSearch(reader, search, job, top, pace)
	if not reader or not reader.stage or (reader.search or FX) ~= search then return end
	local q = reader.request
	if not q or q.place.kind ~= "home" or not q.current() then return end
	local built, ready, rev = FX.isBuilt(), Store.mapsReady(), reader.revision
	local wants = Fmt.setWants()
	local result = searchModel(reader.place, search, {query=job.text, top=top, n=job.n, rerank=job.rerank})
	result.wants = wants
	reader.stage(result.items, pace, reader)
	return function()
		if q.current() and built == FX.isBuilt() and ready == Store.mapsReady() and rev == reader.revision then
			q.result, q.revision = result, rev
		end
	end
end
Store.registerLoader("matches", { words = "Finding matches", stage = stageSearch,
	forPlace = function(ent, reader) return ent.place.kind == "home" and FX.asked(reader and reader.search) end,
	pending = function(ent, reader)
		return ent.place.kind == "home" and FX.isBuilt() and (reader.search or FX).job ~= nil
	end,
	progress = function(_, _, reader)
		local j = (reader.search or FX).job
		if not j or not j.m then return 0, 0 end
		return j.i - 1, #j.m.keys
	end })
local function session()
	local D = Src.Loot()
	local haul = D and D.Haul and C.Ready() and D.Haul("session")
	return haul, haul and haul.at and math.floor(math.max(0, time() - haul.at) / 60)
end
local function age(m)
	if not m then return "" end
	if m == 0 then return "<1m" end
	if m < 60 then return ("%dm"):format(m) end
	return ("%dh %02dm"):format(math.floor(m / 60), m % 60)
end
List.questRev = (List.questRev or 0) + 1
WC.KeptEvents("HarvestChecklist/Home", {
	"QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN",
	"UNIT_QUEST_LOG_CHANGED", "QUEST_LOG_CRITERIA_UPDATE", "PLAYER_ENTERING_WORLD",
}, function(_, event, unit)
	if event == "UNIT_QUEST_LOG_CHANGED" and unit and unit ~= "player" then return end
	List.questRev = List.questRev + 1
end)
local function homeCurrent(model)
	local map, x, y = player()
	local haul, minutes = session()
	if model.map ~= map or model.x ~= x or model.y ~= y or model.haul ~= haul or model.minutes ~= minutes
		or model.me ~= Fmt.me() or model.quests ~= List.questRev
		or model.mapsReady ~= Store.mapsReady() or model.claimsFailed ~= Store.claimsFailed()
		or model.ready ~= C.Ready() then return false end
	local picks = FX.HomePicks()
	if not map then return samePicks(model.picks, picks) end
	local source = model.services
	if not source then return false end
	return current(source, map) and samePicks(model.picks, picks)
end
function List.homeItems(ent, loading, prevItems)
	local reader = Store.reader()
	local search = reader and reader.search or FX
	if FX.asked(search) then return searchModel(ent, search, search, prevItems) end
	local pmap, px, py = player()
	local out = {homeField(search)}
	local state, settledAll, partial = nearestState(loading, pmap, px)
	local available = not loading and pmap and C.Ready()
	local picks = FX.HomePicks()
	local by, source = List.nearestAll(not available and {} or nil, picks)
	local known = available and Store.mapsReady()
	local todo, log, me = 0, List.questRev, Fmt.me()
	if known then
		for _, e in ipairs(source.givers) do
			todo = todo + #todosOf(e)
			C.Checkpoint.Pace()
		end
	end
	local haul, minutes
	if not loading then haul, minutes = session() end
	local sessionWorth
	if haul then
		local _, _, worth = haulList({ filter = "all" })
		sessionWorth = worth
	end
	local hereName = pmap and zoneName(pmap) or "Here"
	local herePlace = pmap and P.list("zone", pmap, hereName) or P.list("nearby", nil, "Here")
	out[#out + 1] = { key = "home:here", name = hereName, dest = WC.Row.Place(herePlace), icon = [[Interface\Icons\INV_Misc_Map_01]], right = "" }
	out[#out + 1] = { key = "home:session", name = "Session", dest = WC.Row.Place(P.list("session", nil, "Session")), icon = [[Interface\Icons\INV_Misc_PocketWatch_01]],
		right = join("   ", age(minutes), sessionWorth) }
	out[#out + 1] = { key = "home:browse", name = "Browse", dest = WC.Row.Place(P.list("browse", nil, "Browse")), icon = [[Interface\Icons\INV_Misc_Book_09]], right = "" }
	out[#out + 1] = WC.Row.Door { key = "home:recent", name = "Recent", dest = WC.Row.Place(P.list("recent", nil, "Recent")), icon = [[Interface\Icons\INV_Misc_Note_01]] }
	local headIndex = #out + 1
	out[headIndex] = true
	local here, tileFinding = 0, false
	for slot, p in ipairs(picks) do
		local r = by[p.key]
		local tile = serviceRow(p, r, state, settledAll, partial, slot)
		if r.finding then tileFinding = true end
		if tile.e then here = here + 1 end
		out[#out + 1] = tile
	end
	out[headIndex] = nearestHeading("head:nearest", state, tileFinding, here)
	local failed = Store.claimsFailed()
	local facts = homeFacts(known and "ready" or state == "nomap" and "nomap" or failed and "failed" or "loading", todo)
	if ent then ent.homeFacts = facts end
	local waiting = (state == "loading" or state == "partial" or (state == "nopos" and not known and not failed) or tileFinding) and true or nil
	return { items = out, homeFacts = facts, waiting = waiting,
		services=source, map=pmap, x=px, y=py, haul=haul, minutes=minutes, me=me, quests=log,
		mapsReady=Store.mapsReady(), claimsFailed=failed, ready=C.Ready(), picks=picks }
end

-- A zone's map rows arrive alongside landmarks, quests, fishing and haul sections.
-- Hold row order and heading membership through orderRows, a row new to the held order at the end
-- (zoneLate), and emit each heading once followed by its rows, in the order they were first held.
local LATER_HEAD = { key = "head:" .. LATER.key }
-- every Added since heading's key (zoneLate), kept across a second run of this file
local laterHeads = List.laterHeads or { [LATER_HEAD.key] = true }
List.laterHeads = laterHeads
-- A row new to a zone's held order goes at the end, so nothing shown moves: under its own heading
-- when that heading is the last shown or not shown yet (a section arriving whole: the player's
-- rule's "under its heading"), else under Added since, a new one when the last is another heading.
local function zoneLate(o, it, groupOf)
	local g = groupOf(it)
	local last, held, later = nil, false, false
	for k, r in pairs(o.rank) do
		local of = o.group[k]
		if r == o.n - 1 then last = of end
		if of ~= nil and of == g then held = true end
		if of == LATER_HEAD.key then later = true end
	end
	if g ~= nil and (g == last or not held) then return g end
	if laterHeads[last] then return last end
	if not later then return LATER_HEAD.key end
	local key = LATER_HEAD.key .. ":" .. o.n
	laterHeads[key] = true
	return key
end
local function zoneRows(ent, items)
	local rows, headOf, headByKey, head = {}, {}, {}, nil
	for _, row in ipairs(items) do
		if row.heading then
			head = row
			headByKey[row.key] = headByKey[row.key] or row
		else
			rows[#rows + 1] = row
			headOf[row.key] = head and head.key or nil
		end
	end
	local prev = ent.order
	local o = orderRows(ent, rows, nil, function(row) return headOf[row.key] end, true, zoneLate)
	if o ~= prev then
		local heads = {}
		if prev and prev.heads then
			for _, g in pairs(o.group) do
				if prev.heads[g] then heads[g] = prev.heads[g] end
			end
		end
		for k, h in pairs(headByKey) do
			heads[k] = { key = h.key, heading = h.heading, cols = h.cols, counted = h.counted }
		end
		o.heads = heads
	end
	local out, by, groups = {}, {}, {}
	for _, row in ipairs(rows) do
		local g = o.group[row.key]
		if g == nil then
			out[#out + 1] = row
		else
			local bucket = by[g]
			if not bucket then
				bucket = {}
				by[g] = bucket
				groups[#groups + 1] = g
			end
			bucket[#bucket + 1] = row
		end
	end
	local saved = o.heads or {}
	for _, g in ipairs(groups) do
		local h = headByKey[g] or saved[g]
		if laterHeads[g] then
			out[#out + 1] = { key = g, heading = LATER.name, right = tostring(#by[g]) }
		elseif h then
			-- a heading that counts its rows counts the rows held under it
			out[#out + 1] = { key = h.key, heading = h.heading, right = h.counted and tostring(#by[g]) or h.right, cols = h.cols }
		end
		for _, row in ipairs(by[g]) do out[#out + 1] = row end
	end
	return out
end

-- the place's items (each list's, the thing's, Home's)
-- Market results acquire their links and names here. Unseen items stay lazy.
function List.marketRow(id, f)
	return { key = "item:" .. id, item = id, name = "", right = "", link = { item = id },
		dest = WC.Row.Place(P.thing("item:" .. id)), facts = f, resolve = List.marketName }
end
function List.heldRow(id, f)
	return itemRow(id, f.cheapest and money(f.cheapest) or f.read and "No buyout seen" or "No scan", { item = id, facts = f })
end
function List.marketName(it)
	local full = List.heldRow(it.item, it.facts)
	it.name, it.icon, it.right = full.name, full.icon, full.right
end
Store.registerLoader("market", { words = "Reading the market",
	forPlace = function(ent) return ent.place.set == "market" end,
	pending = MK.pending, progress = MK.progress,
	work = function(ent) return MK.work(ent.place, ent.filter, List.marketRow) end })

-- Read on entry, not on Home or on every repaint. A new post must not move
-- the selection while someone is reading. Keep the posted variant intact.
local function recentRows(ent)
	if not ent.order or ent.reorder then
		local chat = WC.Use("chatLinks")
		if not (chat and chat.recent) then
			return { { key = "missing", note = "Chat links need Simple Controller: Keyboard." } }
		end
		ent.order = chat.recent("item",Store.recent)
		if not ent.order then return { { key = "unavailable", note = "Could not read chat links." } } end
	end
	local rows = { { key = "head:chat", heading = "Items linked in chat" } }
	for _, e in ipairs(ent.order) do
		local id = tonumber(e.data:match("^item:(%d+)"))
		if id and id > 0 then
			local name = e.label:sub(2, -2)
			local place = P.thing("item:" .. id, e.data)
			place.name = name
			rows[#rows + 1] = { key = e.link, name = name, icon = Fmt.itemIcon(id) or Fmt.NO_ICON,
				right = e.from, link = { item = id, hyperlink = e.link }, dest = WC.Row.Place(place) }
		end
	end
	if #rows == 1 then rows[2] = { key = "empty", note = "No item links seen in chat yet." } end
	return rows
end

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
		if not map then
			return {items={{key="map",note="Current zone unavailable"}},chips=chips,chip=ent.filter or "all"}
		elseif map == "none" then
			claimsPending = claimsWaiting() or not FX.isZonesCaught()
			items = {}
			FX.eachUnmapped(function(key)
				local e = Store.entryOf(key)
				if e and B.Holds(e,ent.filter or "all") then
					items[#items+1] = P.thingRow(e,nil,false)
				end
			end)
			table.sort(items, byName)
		else
			items, waiting, claimsPending = onMap(ent, map, ent.filter or "all", set == "zone")
		end
	elseif set == "quests" then
		items = Zone.myQuests()
	elseif B.TASKS[set] then
		chips = taskChips[set]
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
			local ready = C.Ready()
			local prof = Src.Professions()
			for line, ids in pairs(prof.LineRecipes or {}) do
				local name = R.SkillLineName(line) or ("Skill " .. line)
				local confirmed = 0
				if ready then
					for _, spell in ipairs(ids) do if FX.witnessOf(spell) then confirmed = confirmed + 1 end end
				end
				items[#items + 1] = { key = "line:" .. line, name = name, right = ready and plural(confirmed, "recipe", "recipes") or Fmt.PENDING,
					icon = prof.ProfessionIcons and prof.ProfessionIcons[line] or nil, dest = WC.Row.Place(P.list("recipes", line, name)) }
			end
			table.sort(items, byName)
			waiting = not ready
		end
	elseif set == "profession" then
		items, waiting = List.professionTrainers(ent, place.arg)
	elseif set == "recent" then
		items = recentRows(ent)
	elseif set == "browse" then
		local items = {
			{ key = "browse:services", name = "Services", right = "", icon = [[Interface\Icons\INV_Misc_Map_01]], dest = WC.Row.Place(P.list("services", nil, "Services")) },
			{ key = "browse:dungeons", name = "Dungeons", right = "", icon = [[Interface\Icons\INV_Misc_Key_14]], dest = WC.Row.Place(P.list("dungeons", nil, "Dungeons")) },
			{ key = "home:professions", name = "Professions", right = "", icon = [[Interface\Icons\Trade_Engineering]], dest = WC.Row.Place(P.list("recipes", nil, "Professions")) },
			{ key = "home:zones", name = "Zones", dest = WC.Row.Place(P.list("zones", nil, "Zones")), icon = [[Interface\Icons\INV_Misc_Map02]], right = "" },
			WC.Row.Door { key = "home:spells", name = "Spells", dest = WC.Row.Place(P.spells()), icon = [[Interface\Icons\INV_Misc_Book_11]] },
		}
		local Mk = Src.Market()
		if Mk then
			local latest = Mk.Latest(Mk.Home())
			items[#items + 1] = { key = "home:market", name = "Market", dest = WC.Row.Place(P.list("market", nil, "Market")), icon = [[Interface\Icons\INV_Misc_Coin_02]],
				rightSample = S.AGE_SAMPLE, right = latest and MK.ago(latest.taken) or "never read" }
		end
		return { items = items }
	elseif set == "services" then
		local map, x = player()
		local state, settledAll, partial = nearestState(false, map, x)
		local by = List.nearestAll((state == "loading" or state == "nomap") and {} or nil)
		local items, anyFinding, here = { true }, false, 0
		for _, p in ipairs(FX.PICKS) do
			local r = by[p.key]
			if r.finding then anyFinding = true end
			local row = serviceRow(p, r, state, settledAll, partial)
			if row.e then here = here + 1 end
			items[#items + 1] = row
		end
		items[1] = nearestHeading("head:services", state, anyFinding, here)
		return { items = items, waiting = (state == "loading" or state == "partial" or anyFinding) or nil }
	elseif set == "dungeons" then
		local items = {}
		for _, inst in ipairs(C.Claims and C.Claims.Instances and C.Claims.Instances() or {}) do
			items[#items + 1] = { key = "instance:" .. inst.id, name = inst.name, atlas = "poi-town",
				right = inst.bosses > 0 and plural(inst.bosses, "boss", "bosses") or "",
				dest = WC.Row.Place(P.thing("instance:" .. inst.id)) }
		end
		return { items = items }
	elseif set == "session" then
		local items = {}
		local D = Src.Loot()
		if D and D.Haul then
			local _, _, worth = haulList({ filter = "all" })
			local k = D.Haul("session").k or 0
			items[#items + 1] = { key = "session:haul", name = "Haul", dest = WC.Row.Place(P.list("haul", nil, "Haul")),
				icon = [[Interface\Icons\INV_Misc_Bag_08]], right = join("   ", worth, plural(k, "kill", "kills")) }
		end
		local recent = P.spells()
		recent.filter = "recent"
		items[#items + 1] = WC.Row.Door { key = "session:recent", name = "Recent effects", dest = WC.Row.Place(recent),
			icon = [[Interface\Icons\INV_Misc_Book_11]], right = tostring(C.SpellRecent.Count()) }
		items[#items + 1] = WC.Row.Door { key = "session:recording", name = "Recording", dest = WC.Row.Place(P.list("recording", nil, "Recording")),
			icon = [[Interface\Icons\INV_Misc_Note_01]] }
		return { items = items }
	elseif set == "haul" then
		chips = HAUL_CHIPS
		items, waiting, right = haulList(ent)
	elseif set == "haulhere" then
		items, waiting = haulHereList(ent)
	elseif set == "zonequests" then
		items = Zone.zoneQuestRows(place.arg)
	elseif set == "market" then
		chips = MK.CHIPS
		items, waiting, right = MK.list(place, ent.filter, List.heldRow, List.marketRow)
	end
	-- what the map showed of itself (Zone.mapSections) and packed quests on this zone, without waiting on Store.claimWork
	if set == "zone" and type(place.arg) == "number" and (ent.filter or "all") == "all" then
		for _, s in ipairs(Zone.mapSections(place.arg)) do
			items[#items + 1] = { heading = s.label, right = s.right, key = "head:" .. (s.part or s.rows[1].key), cols = s.cols }
			for _, r in ipairs(s.rows) do items[#items + 1] = r end
		end
		-- the quests other players' records put in this zone, their first SHOW and a door to all
		local qs = Zone.zoneQuestRows(place.arg)
		if #qs > 0 then
			items[#items + 1] = { heading = "Quests logged here", right = tostring(#qs), key = "head:zq" }
			for i, r in ipairs(qs) do
				if i > SHOW and #qs > SHOW + 1 then
					items[#items + 1] = { key = "all:zq", name = ("All %d"):format(#qs), right = "",
						dest = WC.Row.Place(P.list("zonequests", place.arg, ("%s: quests"):format(zoneName(place.arg)))) }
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
			local head, rows, count = haulHere(place.arg)
			if head then
				items[#items + 1] = head
				for i, r in ipairs(rows) do
					if i > SHOW and count > SHOW + 1 then
						items[#items + 1] = { key = "all:haul", name = ("All %d"):format(count), right = "",
							dest = WC.Row.Place(P.list("haulhere", place.arg, ("%s: your haul"):format(zoneName(place.arg)))) }
						break
					end
					items[#items + 1] = r
				end
			end
		end
	end
	if set == "zone" then items = zoneRows(ent, items) end
	items = items or {}
	if (waiting or claimsPending) and #items == 0 then
		items = pendingRow()
	end
	local rows = 0
	for _, it in ipairs(items) do
		if not (it.heading or it.note) then rows = rows + 1 end
	end
	if #items == 0 and not waiting and not claimsPending then
		items[1] = { key = "empty", note = set == "todo" and "No quests to take or turn in here."
			or chips and "Nothing in this view. Choose another filter." or "Nothing recorded here yet." }
	end
	return { items = items, chips = chips, chip = ent.filter or "all", waiting = waiting,
		claimsPending = claimsPending or nil, count = not claimsPending and rows or nil, right = right }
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
	elseif B.TASKS[place.set] then
		local rows = {}
		tasks(ent,e,pmap,px,py,rows)
		for _,it in ipairs(rows) do out[it.key]=List.resolve(it) end
	else
		return nil
	end
	return out
end
function List.of(ent, links, prevItems)
	if ent.place.kind == "home" then return List.homeItems(ent, false, prevItems) end
	local state = { place = ent.place, filter = ent.filter, source = ent.source, find = ent.find, links = links,
		order = ent.order, reorder = ent.reorder }
	local result = model(state)
	result.order = state.order
	return result
end

-- A request owns its dependencies and last completed projection. Freeze
-- navigation inputs before any decode, layout or catalogue job can yield.
local function snapshot(ent,links)
	local place = {}
	for k,v in pairs(ent.place) do place[k]=v end
	local mine, shipped = C.Fused.Packs()
	return {place=place,address=ent.address,part=ent.part,filter=ent.filter,find=ent.find,source=ent.source,
		map=R.PlayerMap(),order=ent.order,reorder=ent.reorder,query=ent.query,after=ent.after,
		links=links and {quote=links.quote,buy=links.buy,sell=links.sell},
		tx=C.JournalTx(),root=FX.root(),pack=C.Claims.Generation(),mine=mine,shipped=shipped,
		home=place.kind=="home" and (ent.find or FX.want)}
end
local function matches(q,ent,links)
	local p,a = ent.place,q.place
	local mine, shipped = C.Fused.Packs()
	return q.tx==C.JournalTx() and q.root==FX.root() and q.pack==C.Claims.Generation()
		and q.mine==mine and q.shipped==shipped
		and q.address==ent.address and q.filter==ent.filter and q.source==ent.source and q.find==ent.find
		and q.part==ent.part and q.map==R.PlayerMap() and q.home==(p.kind=="home" and (ent.find or FX.want))
		and a.id==p.id and a.key==p.key and a.kind==p.kind and a.set==p.set and a.arg==p.arg
		and a.map==p.map and a.to==p.to and a.variant==p.variant and a.part==p.part
		and (q.links==links or q.links and links and q.links.quote==links.quote
			and q.links.buy==links.buy and q.links.sell==links.sell)
end
local function staticChips(place)
	if place.kind ~= "list" then return nil end
	local set = place.set
	if set == "nearby" or set == "zone" then return KIND_CHIPS end
	if B.TASKS[set] then return taskChips[set] end
	if set == "haul" then return HAUL_CHIPS end
	if set == "market" then return MK.CHIPS end
	if set == "recipes" and place.arg then return Item.RECIPE_CHIPS end
	if set == "spells" then
		return {
			{ key = "recent", name = "Recent " .. C.SpellRecent.Count(), sample = "Recent " .. C.SpellRecent.limit },
			{ key = "all", name = "Verified" }, { key = "spell", name = "Spells" }, { key = "aura", name = "Auras" },
			{ key = "client", name = "All client" },
		}
	end
end
local function keepField(held, ent)
	if not (held and held.items and held.items[1] and held.items[1].kind == "field") then return held end
	local typed = ent.find or ""
	local f = held.items[1]
	f.name = typed ~= "" and typed or (ent.place.set == "spells" and "Search spells" or ("Search " .. (ent.place.name or "recipes")))
	f.placeholder, f.asked = typed == "", typed ~= ""
	held.chip, held.waiting = ent.filter or "all", true
	return held
end
local function coldItems(ent)
	local place = ent.place
	if place.set == "spells" or (place.set == "recipes" and place.arg) then
		local typed = ent.find or ""
		local key = place.set == "spells" and "spells:find" or "recipes:find"
		local hint = place.set == "spells" and "Search spells" or ("Search " .. (place.name or "recipes"))
		return {
			{ key = key, name = typed ~= "" and typed or hint, kind = "field", widget = { type = "search" }, placeholder = typed == "", asked = typed ~= "" },
			{ key = "pending", kind = "fact", name = Fmt.PENDING, quiet = true },
		}
	end
	return pendingRow()
end
local function buildModel(ent, links, prevItems)
	local reader = Store.reader()
	reader.awaited = {}
	local wants = Fmt.setWants()
	local result = List.of(ent, links, prevItems)
	result.awaited, result.wants = reader.awaited, wants
	return result
end
local function failedModel(place, ent)
	return { items = { { key = "error", note = "This page could not be calculated." } },
		chips = staticChips(place), chip = ent.filter or "all", failed = true,
		awaited = {}, wants = { items = {}, spells = {}, quests = {}, npcs = {} } }
end
local function takeResult(q, ent, reader, home)
	q.last,q.result,q.held = q.result,nil,nil
	if q.last.input then ent.prepared = q.last end
	if home then ent.homeFacts = q.last.homeFacts end
	reader.awaited = q.last.awaited or {}
	return q.last
end
-- Step inline only when the place's checkpoint inputs are already unpacked, so cold
-- checkpoint clicks never decode SavedVariables blocks synchronously.
local function isHot(place, map)
	local set = place.set
	if set == "spells" or set == "market" or set == "haul" or set == "haulhere" then return true end
	if set == "zone" or set == "nearby" or B.TASKS[set] then
		return map ~= nil and FX.cachedPosting("byMap", map) ~= nil
	end
	if place.kind == "home" then
		if not C.Ready() then return false end
		for _, p in ipairs(FX.HomePicks()) do
			if not FX.cachedPosting("services", p.key) then return false end
		end
		return true
	end
	return false
end
function List.prepare(ent,links,reader,deadline)
	local q = reader.request
	local sameEnt = reader.place == ent
	if not q or not sameEnt or not matches(q,ent,links) then
		local samePage = false
		if sameEnt and reader.wait and q then
			local p, a = ent.place, q.place
			samePage = a ~= nil
				and q.address==ent.address and q.filter==ent.filter and q.source==ent.source and q.find==ent.find
				and q.part==ent.part and q.home==(p.kind=="home" and (ent.find or FX.want))
				and a.id==p.id and a.key==p.key and a.kind==p.kind and a.set==p.set and a.arg==p.arg
				and a.map==p.map and a.to==p.to and a.variant==p.variant and a.part==p.part
		end
		local held = sameEnt and q and (q.last or q.held) or nil
		q = snapshot(ent,links)
		if q.place.kind ~= "home" then q.held = held and keepField(held, ent) end
		Store.asking(reader,q.place)
		reader.reset(samePage)
		if reader.search then FX.unregisterSearch(reader.search); reader.search = nil end
		if q.place.kind=="home" and q.find~=nil then
			reader.search = {}
			FX.search(q.find,reader.search)
			Store.wake()
		end
		if not sameEnt then reader.lastSpells = nil end
		reader.request,reader.place,reader.spell,reader.ways = q,ent,nil,nil
		q.current = function() return reader.request==q and matches(q,ent,links) end
	end
	local place = q.place
	local home = place.kind=="home" and not FX.asked(reader.search)
	-- A dependency can change between staging and the paint that consumes it.
	if q.result and (home and homeCurrent(q.result) or not home and q.revision == reader.revision) then
		local res = takeResult(q, ent, reader, home)
		if not home or not next(reader.awaited) or Store.finding(reader) then return res end
	end
	if not home and (not (q.tx and q.tx.restored) or place.kind=="chart" or place.kind=="map" or place.kind=="home") then
		local prevItems = q.held and q.held.items or q.last and q.last.items or nil
		local res = Store.withSlice(deadline, Store.read, reader, buildModel, ent, links, prevItems)
		q.last = res
		return res
	end
	if home and q.last and not next(q.last.awaited or {}) and homeCurrent(q.last) then
		reader.awaited = q.last.awaited or {}
		return q.last
	end
	local kept = ent.prepared
	if kept and not matches(kept.input,ent,links) then kept = nil end
	if home and kept and not kept.waiting and not next(kept.awaited) and homeCurrent(kept) then
		q.last, ent.homeFacts = kept, kept.homeFacts
		return kept
	end
	if q.failed then
		reader.awaited = {}
		return failedModel(place, ent)
	end
	local slot = "model:"..tostring(reader)
	reader.model = slot
	if (not home or C.Ready()) and not Store.pending(slot) then
		local input = snapshot(ent,links)
		local job
		job = Store.want(reader,slot,0,function()
			local map = place.set=="zone" and place.arg or place.set=="nearby" and input.map
			C.Checkpoint.Slice(Store.pace)
			local side,id = (place.key or ""):match("^(%a+):(%d+)$")
			if map then FX.posting("byMap",map,Store.pace)
			elseif side=="quest" then FX.posting("byQuest",tonumber(id),Store.pace)
			elseif side=="item" then Store.observations(tonumber(id)) end
			local revision = reader.revision
			local result = buildModel(input, input.links)
			result.input = input
			C.Checkpoint.Slice(nil)
			if not job.inline and reader.stage then reader.stage(result.items,Store.pace,reader) end
			return function()
				q.result, q.revision = result, revision
				if not job.inline then reader.notify("model") end
			end
		end,q,nil,q.current)
		job.reader, job.label = reader, "model:" .. (place.id or place.set or place.kind or "?")
		job.onError = function(err)
			q.failed = tostring(err)
			reader.awaited = {}
			if not job.inline then reader.notify("model") end
		end
	end
	local hotMap = place.set == "zone" and place.arg or R.PlayerMap()
	if deadline and Store.pending(slot) and isHot(place, hotMap) then
		Store.step(slot, deadline)
		if q.result and (home and homeCurrent(q.result) or not home and q.revision == reader.revision) then
			return takeResult(q, ent, reader, home)
		end
		if q.failed then
			reader.awaited = {}
			return failedModel(place, ent)
		end
	end
	local fallback = q.last or kept or q.held
	if fallback then
		reader.awaited = fallback.awaited or reader.awaited
		return fallback
	end
	if place.kind == "home" then
		q.skeleton = q.skeleton or Store.read(reader, List.homeItems, ent, true)
		q.skeleton.awaited = q.skeleton.awaited or {}
		reader.awaited = q.skeleton.awaited
		return q.skeleton
	end
	return { items = coldItems(ent), chips = staticChips(place), chip = ent.filter or "all",
		waiting = true, pendingModel = true, awaited = {}, wants = { items = {}, spells = {}, quests = {}, npcs = {} } }
end
