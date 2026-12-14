-- Home, search results, held list order and page composition.
local C = HarvestChecklist
local Src, B, R, S = C.Sources, C.Book, C.Game, WC.Style
local Fmt, FX, Store, MK = C.BookFormat, C.BookIndex, C.BookStore, C.BookMarket
local P, Loot, Recipe, Item = C.BookPlaces, C.BookLootModel, C.BookRecipeModel, C.BookItemModel
local Zone, Entity, Spell = C.BookZoneModel, C.BookEntityModel, C.BookSpellModel
local L = Store.loading
local best, zoneName, player, yards, money = Fmt.best, Fmt.zoneName, Fmt.player, Fmt.yards, Fmt.money
local join, plural, todosOf, TRAINER, COIN_ICON = Fmt.join, Fmt.plural, Fmt.todosOf, Fmt.TRAINER, Fmt.COIN_ICON
local function placeOf(e,map) return Store.placeOf(e,map,"page") end
local itemRow, byDistance, byName = P.itemRow, P.byDistance, P.byName
local List = WC.Kept("HarvestChecklist/BookListModel")
C.BookListModel = List

local SHOW = 5 -- Zone links to dedicated quest and haul lists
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
			C.Checkpoint.Pace()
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
	local out,by = {},{}
	for _,it in ipairs(items) do
		local group = o.group[it.key]
		local rows = by[group] or {}
		rows[#rows+1],by[group] = it,rows
	end
	for _,g in ipairs(groups) do
		local rows = by[g.key]
		if rows then
			if g.name then out[#out+1] = {heading=g.name,key="head:"..g.key,right=tostring(#rows)} end
			for _,it in ipairs(rows) do out[#out+1] = it end
		end
	end
	return out
end

-- A list of the things of one map: the player's (Nearby: nearest first, under "Within 100 yd",
-- "Farther", "Spot not known") or another's (by name, a heading a part of the zone the game names
-- at each thing's place, "Not placed" last); filter: a kind (Book's B.KINDS) or "all"
local function materialize(row)
	local map,x,y = player()
	local it = P.thingRow(row.e,row.map,row.map==map,x,y,nil,nil,nil,placeOf)
	for k,v in pairs(it) do if k~="key" then row[k] = v end end
end
local function member(e,map,x,y)
	local r = Store.localRow(e,map,x,y)
	return {e=e,key=r.key,map=map,name=r.name,placed=r.placed,pending=r.pending,dist=r.dist,resolve=materialize}
end
local function onMap(ent, map, filter, isZone)
	local pmap, px, py = player()
	local here = map ~= nil and map == pmap
	local items = {}
	for _, e in ipairs(FX.byMap[map] or {}) do
		C.Checkpoint.Pace()
		if e.maps[map] and B.Holds(e, filter) then items[#items + 1] = member(e,map,px,py) end
	end
	local claimsPending = not map or not Store.mapsReady()
	local pending = claimsPending
	-- The zone holds its complete list, including the sections following these map rows.
	if isZone then ent = nil end
	for _, it in ipairs(items) do pending = pending or it.pending end
	-- none: said, never a blank well (Nearby in a battleground was an empty page)
	if #items == 0 and not pending then
		return { { note = "None seen", key = "note" } }, false, false
	end
	if here then
		-- Keep the provisional order through a return to the same viewport.
		-- Distances become available in place. Moving starts a new ranking.
		local held = Store.nearby
		if ent and not ent.reorder and held and held.map==map and held.x==px and held.y==py and held.filter==filter then
			ent.order = held.order
		end
		local partial = pending or ent and ent.order and ent.order.partial
		local o = orderRows(ent, items, byDistance, function(it)
			if partial then return "here" end
			if it.dist == nil then return "none" end
			return it.dist <= NEAR and "near" or "far"
		end, not partial)
		if ent then
			o.partial = partial
			Store.nearby = {map=map,x=px,y=py,filter=filter,order=o}
		end
		return grouped(items, o, { { key = "here", name = "Here" }, { key = "near", name = ("Within %d yd"):format(NEAR) }, { key = "far", name = "Farther" },
			{ key = "none", name = "Spot not known" } }), pending, claimsPending
	end
	-- another map: a part of it the game names at the thing's place, else the zone's own
	local o = orderRows(ent, items, byName, function(it)
		local p = Store.anchor(it.placed,map)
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

local function todoList(ent)
	local pmap, px, py = player()
	local filter = ent.filter or "all"
	local items = {}
	for _, e in ipairs(pmap and FX.byMap[pmap] or {}) do
		if e.maps[pmap] and B.Holds(e, "all") and (ent.place.set=="recording" or B.QuestsAt(e)) then
			local base = Store.localRow(e,pmap,px,py)
			local by, secs = {}, {}
			for _, td in ipairs(todosOf(e, base.placed, ent.place.set)) do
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
					local it = member(e,pmap,px,py)
					it.key = it.key .. ":" .. sec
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
	for _, t in ipairs(B.TASKS[ent.place.set]) do groups[#groups + 1] = { key = t.key, name = filter == "all" and t.name or nil } end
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
	if not (Store.mapsReady() and FX.zonesCaught) then return {}, true end
	local pmap = player()
	local counts = FX.zoneCounts()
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

-- e's row in need p's list, nil when it neither answers nor is unchecked: an unchecked one's row
-- leads with what would check it ("open its shop", its lead: kept before the distance as the
-- player walks) and its preview says what that would tell
function List.pickRow(e, p, pmap, px, py)
	local a = FX.answers(e, p)
	if a == "no" then return nil end
	local here = pmap and e.maps[pmap]
	local it = P.thingRow(e, here and pmap or nil, here and true or false, px, py, nil, nil, p.key)
	it.service = p.key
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
	for _,e in ipairs(FX.serviceList(p.key)) do
		items[#items+1] = List.pickRow(e,p,pmap,px,py)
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
	for _, e in ipairs(FX.serviceList("trainer")) do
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
				dest = WC.Row.Place(P.list("profession", line, ("%s trainers"):format(name))) }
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
	for _, e in ipairs(FX.serviceList("trainer")) do
		local whose = FX.professionsOf(e)[line]
		if whose then
			local here = pmap and e.maps[pmap]
			local it = P.thingRow(e, here and pmap or nil, here and true or false, px, py)
			it.service, it.elsewhere = "trainer", not here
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

-- Home and Services share one pass over the current map.
function List.nearestAll(entries)
	local pmap, px, py = player()
	local by = {}
	for _,p in ipairs(FX.PICKS) do
		by[p.key] = {here=0,all=0,unchecked=0}
	end
	local function tally(e, membership)
		local here = pmap and e.maps[pmap]
		local placed, solved, finding
		for key, a in pairs(membership) do
			local r = by[key]
			local k = a=="yes" and "all" or "unchecked"
			r[k] = r[k]+1
			if here then
				if a == "yes" then r.here = r.here + 1 end
				if not solved then
					solved = true
					placed, finding = placeOf(e, pmap)
				end
				local available = Store.forService(e,pmap,placed,key)
				local d
				if available and not available.reference then
					for _,anchor in ipairs(Store.anchors(available,pmap,e,key)) do
						if anchor.kind=="spot" and (not anchor.surfaces or next(anchor.surfaces)) then
							d = anchor.yards
							break
						end
					end
				end
				-- an answer here whose place is still being found: the nearest not known yet
				if finding then r.finding = true end
				local slot = a == "yes" and "best" or "near"
				local was = r[slot]
				if d and (not was or d < was.dist or d == was.dist and Fmt.keyOf(e) < Fmt.keyOf(was.e)) then
					r[slot] = { e = e, dist = d, placed = available, map = pmap }
				end
			end
		end
	end
	for _, e in ipairs(entries or FX.byMap[pmap] or {}) do
		local membership = FX.answersOf(e)
		tally(e,membership)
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
local function hitRow(row)
	local l = row.result
	local pmap, px, py = player()
	local it
	if l.spell then
		it = Spell.spec(l.spell, l.name, "Spell · #" .. l.spell)
	elseif l.quest then
		local ref = not C.Claims.Quest(l.quest) and not Store.book.quests[l.quest]
		it = { key=l.key, name=l.name, link={quest=l.quest}, atlas=Fmt.ART.quest, unseen=ref,
			dest=WC.Row.Place(P.thing(l.key)), right=ref and C.Claims.REFERENCE or "Quest" }
	elseif l.recipe then
		it = { key=l.key, name=C.Recipes[l.recipe][1], link={spell=l.recipe},
			dest = WC.Row.Place(P.thing(l.key)), resolve=recipeHit, why="recipe" }
	elseif l.item then
		-- the packs' name of it (the client's), the game's with its icon and its first way to get it
		-- once the row is painted (fill: never a hundred items asked of the server at once)
		it = { key = l.key, item = l.item, name = l.name or "An item", right = "", link = { item = l.item },
			dest = WC.Row.Place(P.thing(l.key)), resolve = Item.itemHit, why = "item" }
	else
		it = P.thingRow(l.e, l.here and pmap or nil, l.here and true or false, px, py, nil, l.base, nil, placeOf)
		it.why = l.why or FX.why(l.e, l.hit)
		if l.e.referenceOnly then it.right = C.Claims.REFERENCE end
	end
	if it.resolve then it.resolve(it); it.resolve = nil end
	for k,v in pairs(it) do row[k] = v end
end
local function findRows(ent, out,result)
	-- (nothing answered yet: the status in the band says what it waits on)
	if result.query == nil or result.query == "" then return end
	-- the whole index answered, or what of it is built so far (said in the band, and by the count)
	local whole = Store.mapsReady() and FX.built
	local function page(step, words)
		out[#out + 1] = WC.Row.Command { key = "page:" .. step, name = words,
			action = { words = words, fn = function() FX.page(step) Store.wake() end } }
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
	local count = plural(result.n, "match", "matches") .. (whole and "" or " so far")
	for _, it in ipairs(grouped(items, o, { { key = "hits", name = count } })) do out[#out + 1] = it end
	if result.n == 0 then out[#out + 1] = { note = whole and "0 matches" or "Coverage pending", key = "note" } end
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
	if not sections then return out, true end
	for _, s in ipairs(sections) do
		local part = s.part or s.way
		out[#out + 1] = WC.Row.Block { heading = s.label, part = part, right = s.right,
			key = "head:" .. (part or s.rows[1] and s.rows[1].key or #out+1), cols = s.cols }
		for _, r in ipairs(s.rows) do out[#out + 1] = r end
	end
	if #out == 0 then
		if not FX.localItemsReady() then return {{key="pending",note="Coverage pending"}}, true end
		out[1] = { note = "Nothing more known", key = "note" }
	end
	return out, false
end

local function homeFacts(ready, count, distance, todo)
	return {
		{ "Things", ready and S.Count(count) or "…", role = "secondary" },
		{ "Nearest", ready and (distance and yards(distance) or "--") or "…", role = "secondary", sample = S.YARD_SAMPLE },
		{ "To do", ready and S.Count(todo) or "…", role = "secondary" },
	}
end
function List.homeItems(ent,answer)
	local pmap = player()
	local out = {}
	local typed = FX.want or FX.query
	out[1] = { key = "home:find", name = typed ~= "" and typed or "Search", kind = "field", widget = { type = "search" }, placeholder = typed == "",
		asked = FX.asked() }
	if FX.asked() then
		local result = { items = out, homeFacts = homeFacts(), after = ent.after, order = ent.order, query = ent.query, reorder = ent.reorder }
		if not answer and FX.prepared then
			local ready = FX.prepared
			FX.prepared = nil
			if ready.ent==ent and ready.top==FX.top then return ready.model end
		end
		findRows(result, out,answer or FX)
		return result
	end
	local known = pmap and Store.mapsReady()
	local by = List.nearestAll(known and FX.byMap[pmap] or {})
	local nHere, nearest, nd, finding = 0, nil, nil, false
	local _, px, py = player()
	local todo = 0
	if known then
		for _, e in ipairs(pmap and FX.byMap[pmap] or {}) do
			if e.maps[pmap] and B.Holds(e, "all") then
				nHere = nHere + 1
				local row = Store.localRow(e,pmap,px,py)
				finding = finding or row.pending or false
				local d = row.dist
				if d and (not nd or d < nd) then nearest, nd = e, d end
				if B.QuestsAt(e) then todo = todo + #todosOf(e,row.placed) end
			end
		end
	end
	local D = Src.Loot()
	local sessionWorth, sessionStart
	if D and D.Haul then
		local _, _, worth = haulList({ filter = "all" })
		sessionWorth = worth
		sessionStart = D.Haul("session").at
	end
	local function sessionAge()
		if not sessionStart then return "" end
		local s = math.max(0, time() - sessionStart)
		if s < 60 then return "<1m" end
		local m = math.floor(s / 60)
		if m < 60 then return ("%dm"):format(m) end
		return ("%dh %02dm"):format(math.floor(m / 60), m % 60)
	end
	local placedHere = known and not finding
	out[#out + 1] = { heading = pmap and zoneName(pmap) or "Here", key = "head:here" }
	out[#out + 1] = { key = "home:nearby", name = "Nearby", dest = WC.Row.Place(P.list("nearby", nil, "Nearby")), icon = [[Interface\Icons\INV_Misc_Map_01]],
		rightSample = S.COUNT_SAMPLE .. "   " .. S.YARD_SAMPLE,
		right = not known and "" or (placedHere and nearest) and ("%d   %s"):format(nHere, yards(nd)) or tostring(nHere) }
	out[#out + 1] = { key = "home:session", name = "Session", dest = WC.Row.Place(P.list("session", nil, "Session")), icon = [[Interface\Icons\INV_Misc_PocketWatch_01]],
		right = join("   ", sessionAge(), sessionWorth) }
	out[#out + 1] = { key = "home:browse", name = "Browse", dest = WC.Row.Place(P.list("browse", nil, "Browse")), icon = [[Interface\Icons\INV_Misc_Book_09]], right = "" }
	out[#out + 1] = WC.Row.Door { key = "home:recent", name = "Recent", dest = WC.Row.Place(P.list("recent", nil, "Recent")), icon = [[Interface\Icons\INV_Misc_Note_01]] }
	local function door(key, name, place, filter, right)
		place.filter = filter
		out[#out+1] = WC.Row.Door { key = "home:" .. key, name = name, dest = WC.Row.Place(place), right = right }
	end
	local npc = not WC.InCombat() and R.UnitNpc("target")
	if npc then door("target", C.NpcName(npc), P.thing("npc:" .. npc), nil, "Target") end
	local nearestHead = { heading = "Nearest", key = "head:nearest" }
	out[#out + 1] = nearestHead
	local tiles, here = {}, 0
	-- a tile: the nearest answer here; else the nearest thing here that might answer but no record
	-- has checked ("?" and its distance; the preview names it and what would check it)
	for slotIdx, p in ipairs(FX.HomePicks()) do
		local best, _, _, near, _, pfinding = List.nearest(p, by)
		-- its nearest known once the book is and its answers' places here are found
		local settled = known and px and not pfinding
		local sub = settled and (best or near) or nil
		local tile = { key = "pick:" .. p.key, tile = true, slot = slotIdx, service = p.key, pick = p, name = p.short or p.name, icon = p.icon, dest = WC.Row.Place(P.list("pick", p.key, p.name)),
			e = sub and sub.e, map = sub and sub.map, placed = sub and sub.placed,
			-- dim once known with no answer on this map (elsewhere, unchecked, none: the mock's): until
			-- then a tile is "not known yet", never "none" (visual critique r3)
			quiet = settled and not sub }
		if sub and not best then tile.unchecked, tile.lead = true, "?" end
		tile.right = (not settled and "") or (sub and List.led(tile, yards(sub.dist)))
			or "--"
		if sub then here = here + 1 end
		tiles[#tiles + 1] = tile
		out[#out + 1] = tile
	end
	if known and px and here==0 and not finding then nearestHead.right = "none on this map" end
	return { items = out, homeFacts = homeFacts(placedHere, nHere, nd, todo) }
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
		dest = WC.Row.Place(P.thing("item:" .. id)), facts = f, resolve = List.marketName }
end
function List.heldRow(id, f)
	return itemRow(id, f.cheapest and money(f.cheapest) or f.read and "No buyout seen" or "No scan", { item = id, facts = f })
end
function List.marketName(it)
	local full = List.heldRow(it.item, it.facts)
	it.name, it.icon, it.right = full.name, full.icon, full.right
end
L.reader("market", { words = "Reading the market", pending = MK.pending, progress = MK.progress,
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
			claimsPending = not Store.mapsReady() or not FX.zonesCaught
			items = {}
			for key,count in pairs(FX.counts.of) do
				C.Checkpoint.Pace()
				local e = count.none and Store.entryOf(key)
				if e and B.Holds(e,ent.filter or "all") then
					items[#items+1] = P.thingRow(e,nil,false)
				end
			end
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
			for line, ids in pairs(C.LineRecipes) do
				local name = R.SkillLineName(line) or ("Skill " .. line)
				local confirmed = 0
				for _, spell in ipairs(ids) do if FX.recipeWitness(spell) then confirmed = confirmed + 1 end end
				items[#items + 1] = { key = "line:" .. line, name = name, right = plural(confirmed, "recipe", "recipes"),
					icon = C.ProfessionIcons and C.ProfessionIcons[line] or nil, dest = WC.Row.Place(P.list("recipes", line, name)) }
			end
			table.sort(items, byName)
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
		local by = List.nearestAll()
		local map,x = player()
		local known = map and x and Store.mapsReady()
		local items = {}
		for _, p in ipairs(FX.PICKS) do
			local best, _, _, near, _, pfinding = List.nearest(p, by)
			local settled = known and not pfinding
			local sub = settled and (best or near) or nil
			local row = { key = "pick:" .. p.key, service = p.key, pick = p, name = p.name, icon = p.icon,
				dest = WC.Row.Place(P.list("pick", p.key, p.name)), e = sub and sub.e, map = sub and sub.map, placed = sub and sub.placed }
			if sub and not best then row.unchecked, row.lead = true, "?" end
			row.right = (not settled and "") or (sub and List.led(row, yards(sub.dist)))
				or "--"
			items[#items + 1] = row
		end
		return { items = items }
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
			icon = [[Interface\Icons\INV_Misc_Book_11]], right = tostring(C.SpellRecent.size) }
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
		items, waiting, right = MK.list(place, ent.filter, List.heldRow)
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
	items = items or {}
	if set == "zone" then items = zoneRows(ent, items) end
	-- Visible members are useful before every position has been resolved.
	if (waiting or claimsPending) and (set=="nearby" or set=="zone" or B.TASKS[set]) then
		items[#items+1] = {key="pending",note="Coverage pending"}
		waiting = false
	elseif waiting and not ent.shownRows then
		return { items = {}, chips = chips, chip = ent.filter or "all", waiting = true, right = right }
	end
	local rows = 0
	for _, it in ipairs(items) do
		if it.heading and claimsPending then it.right = nil end
		if not (it.heading or it.note) then rows = rows + 1 end
	end
	if rows > 0 then ent.shownRows = true end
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
		if pmap and e.maps[pmap] and B.Holds(e, "all") then
			local base = P.thingRow(e, pmap, true, px, py)
			local by = {}
			for _, td in ipairs(todosOf(e, base.placed, ent.place.set)) do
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
function List.of(ent, links)
	if ent.place.kind == "home" then return List.homeItems(ent) end
	local state = { place = ent.place, filter = ent.filter, source = ent.source, find = ent.find, links = links,
		order = ent.order, reorder = ent.reorder, shownRows = ent.shownRows }
	local result = model(state)
	result.order, result.shownRows = state.order, state.shownRows
	return result
end

-- A restored directory can be entirely cold. Build and lay out the
-- requested page on its owner's job before exposing any interactive rows.
function List.prepare(ent,links,owner)
	local place = ent.place
	local tx = C.journal.tx
	if not (tx and tx.restored) or place.kind=="chart" or place.kind=="map"
		or place.kind=="home" and FX.asked() then return List.of(ent,links) end
	local pending = ent.prepare
	if pending and pending.filter==ent.filter and pending.tx==tx and (pending.result or Store.pending(pending.slot)) then
		if pending.result then
			ent.prepare=nil
			ent.prepared={filter=ent.filter,tx=tx,result=pending.result}
			return pending.result
		end
	else
		local request = {filter=ent.filter,tx=tx}
		ent.prepare = request
		local function current()
			return ent.prepare==request and ent.filter==request.filter and tx==C.journal.tx
		end
		local slot = "model:"..tostring(ent)
		request.slot = slot
		Store.want(owner,slot,0,function()
			local map = place.set=="zone" and place.arg or (place.set=="nearby" or place.kind=="home") and player()
			C.Checkpoint.Slice(Store.pace)
			local side,id = (place.key or ""):match("^(%a+):(%d+)$")
			-- Keep the weak posting alive through model construction.
			local posting
			if map then posting = FX.posting("byMap",map,Store.pace)
			elseif side=="quest" then posting = FX.posting("byQuest",tonumber(id),Store.pace)
			elseif side=="item" then posting = FX.posting("byItem",tonumber(id),Store.pace) end
			local result = List.of(ent,links)
			C.Checkpoint.Slice(nil)
			if owner=="page" then C.BookList.stage(result.items,Store.pace) end
			return function()
				request.result=result
				if owner=="page" then Store.dirty("list") end
			end
		end,request,nil,current)
	end
	local kept = ent.prepared
	if kept and kept.filter==ent.filter and kept.tx==tx and kept.result then
		return kept.result
	end
	return {items={{key="pending",note="Reading records"}},waiting=true,loading=true}
end
