-- Addresses, breadcrumbs and the rows that link records.
local C = HarvestChecklist
local B, T, R, Fmt = C.Book, C.Places, C.Game, C.BookFormat
local FX, Store = C.BookIndex, C.BookStore
local keyOf, itemName, questTitle, nameOf, zoneName = Fmt.keyOf, Fmt.itemName, Fmt.questTitle, Fmt.nameOf, Fmt.zoneName
local player, join, whereWords, NO_ICON = Fmt.player, Fmt.join, Fmt.whereWords, Fmt.NO_ICON
local placeOf, pace = Store.placeOf, Store.pace
local P = WC.Kept("HarvestChecklist/BookPlaces")
C.BookPlaces = P

function P.home() return { id = "home", kind = "home" } end
function P.list(set, arg, name) return { id = "list:" .. set .. ":" .. tostring(arg or ""), kind = "list", set = set, arg = arg, name = name } end
function P.spells() return P.list("spells", nil, "Spells") end
local records = { npc = true, object = true, quest = true, item = true, recipe = true, spell = true }
function P.thing(key, to)
	local subject = key:match("^([^:]+):%d+$")
	return { id = "thing:" .. key, kind = "thing", key = key, to = to, record = records[subject] }
end
function P.spell(id) return P.thing("spell:" .. id) end
function P.spellName(id, info, packed)
	info = info or R.SpellInfo(id)
	if info and info.name then return info.name end
	return packed and packed.name or C.Spells.Name(id) or R.SpellName(id) or ("Spell #" .. id)
end
function P.map(from) return { id = "map:" .. from.place.id, kind = "map", from = from } end
-- an item's prices over time, given the whole page (the window design, 2.2)
function P.chart(id, house) return { id = "chart:" .. id, kind = "chart", item = id, house = house or C.BookMarket.chartHouse() } end

function P.referenceRow(kind, id, role)
	local key = kind .. ":" .. id
	return { key="ref:" .. role .. ":" .. key, name=role == "" and P.thingName(key) or role .. " " .. P.thingName(key), right=C.Claims.REFERENCE,
		unseen=true, dest=WC.Row.Place(P.thing(key)), link=(kind=="quest" or kind=="item") and {[kind]=id} or nil }
end
function P.referenceSource(rows, ref)
	if not ref then return end
	rows[#rows+1] = { key="reference", name=C.Claims.REFERENCE, right=ref.source.build }
end

-- Unverified points stay in the display model, outside the placement solver.
function P.referencePoints(e)
	local b = (e.npc and C.Claims.BaselineNpc or C.Claims.BaselineObject)(e.npc or e.object)
	local points, c = {}, e.claims or {}
	for map, pts in pairs(b and b.points or {}) do
		if not (T.HasLiveEvidence(C.Facts(), map, e.npc) or e.points and e.points[map] or c.points and c.points[map]
			or c.near and c.near[map] or c.died and c.died[map] or c.drops and c.drops.cells[map]
			or e.npc and C.Fused and C.Fused.Lookup(e.npc, map)) then
			points[map] = pts
		end
	end
	return points
end
local function referencePlacement(map, points)
	local m = C.Map(map)
	if not m then return end
	local spots = {}
	for i, p in ipairs(points) do spots[i] = { x=p.x*m.w/1000, y=p.y*m.h/1000 } end
	return { spots=spots, areas={}, reference=true }
end
function P.referencePlace(map, pts, prefix)
	local name = Fmt.zoneName(map)
	return { key="ref:map:" .. map, name=prefix .. name .. (" (%.1f, %.1f)"):format(pts[1].x/10, pts[1].y/10),
		right=C.Claims.REFERENCE, map=map, placed=referencePlacement(map, pts), dest=WC.Row.Place(P.list("zone",map,name)) }
end
function P.subjectMap(e)
	local here = player()
	local map = here and e.maps[here] and here or Fmt.lastMap(e)
	if map then return map end
	local points = P.referencePoints(e)
	return here and points[here] and here or next(points)
end
function P.subject(e, map, placed, service)
	if not e then return end
	map = map or P.subjectMap(e)
	if not map then return end
	local pending
	if not placed then
		local pts = P.referencePoints(e)[map]
		if pts then placed = referencePlacement(map, pts) else placed, pending = placeOf(e, map) end
	end
	return { key = keyOf(e), name = nameOf(e), e = e, service = service, map = map, placed = placed, pending = pending }
end

function P.hasMap(e, map)
	if not map then return false end
	if e.maps[map] then return true end
	return next(e.maps) == nil and P.referencePoints(e)[map] ~= nil
end
P.WHERE = "Where"
-- a thing seen on map as a row (here: on the player's map, its place asked and the distance said);
-- base: its Fmt.thingBase when made ahead
function P.thingRow(e, map, here, px, py, keySuffix, base)
	base = base or Fmt.thingBase(e)
	local item = { key = keyOf(e) .. (keySuffix or ""), e = e, name = base.name, dest = WC.Row.Place(P.thing(keyOf(e))), map = map,
		mark = base.mark, unseen = base.unseen, offered = base.offered, ready = base.ready, atlas = base.atlas, icon = base.icon }
	if map and P.hasMap(e, map) then
		local placed, pending
		if e.maps[map] then
			placed, pending = placeOf(e, map)
		else
			placed = referencePlacement(map, P.referencePoints(e)[map])
		end
		item.placed, item.pending = placed, pending
		if here then
			item.distance = true
			item.dist = not pending and B.Distance(placed, px, py) or nil
			item.right = pending and "finding" or whereWords(placed, px, py)
		else
			item.right = pending and "finding" or (placed and "" or "spot ?")
		end
	elseif base.atWords then
		item.map, item.right = base.at, base.atWords
	else
		item.map, item.right = Fmt.lastSeen(e)
	end
	return item
end

local function itemRow(id, right, extra)
	local it = { key = "item:" .. id, name = itemName(id) or C.Claims.ItemName(id) or "An item the game has not sent yet", icon = Fmt.itemIcon(id) or NO_ICON,
		right = right or "", link = { item = id }, dest = WC.Row.Place(P.thing("item:" .. id)) }
	for k, v in pairs(extra or {}) do it[k] = v end
	return it
end
P.itemRow = itemRow
-- a section's columns (titles) and its rows' values (each row's cols), the columns no row has a value in
-- left out
function P.columns(titles, rows)
	local keep = {}
	for j in ipairs(titles) do
		for _, r in ipairs(rows) do if r.cols and (r.cols[j] or "") ~= "" then keep[#keep + 1] = j break end end
	end
	local out = {}
	for _, j in ipairs(keep) do out[#out + 1] = titles[j] end
	for _, r in ipairs(rows) do
		if r.cols then
			local v = {}
			local where
			for index, j in ipairs(keep) do
				v[index] = r.cols[j] or ""
				if j == r.where then where = index end
			end
			r.cols, r.where = v, where
		end
	end
	return out
end
-- a row of another's thing as values in columns: the values, then where it is (the row's own words)
function P.valuesRow(row, values)
	values[#values + 1] = row.right or ""
	row.cols, row.right, row.where = values, "", row.distance and #values
	row.distance = nil
	return row
end
-- Get it's ways after buying, selling and making, in its order (most direct first): the row's words
-- for the way (things named at its right), or for one thing and for many; the level's name
P.GET = {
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
P.GET_KEY = { sell = "getsell", mine = "getmine", herb = "getherb", skin = "getskin", fish = "getfish", pick = "getpick",
	drop = "getdrop", roll = "getroll", open = "getopen", inside = "getin" }
P.GET_SIDE, P.GET_LIST = {}, { sell = "Sold by" }
for way, side in pairs(P.GET_KEY) do P.GET_SIDE[side] = way end
for _, g in ipairs(P.GET) do P.GET_LIST[g.way] = g.list end
-- the level keys of a thing's page: its drops' list and its How we know ("npcloot:12", "objectknown:3")
local function levelKey(e, what) return (e.npc and "npc" or "object") .. what .. ":" .. (e.npc or e.object) end
P.LEVEL_SIDE = { npcloot = "loot", objectloot = "loot", npcknown = "known", objectknown = "known" }
-- the key of the thing a level is of ("npcloot", 12 -> "npc:12")
function P.levelOwner(side, id) return (side:gsub("loot$", ""):gsub("known$", "")) .. ":" .. id end
-- a quest's page: who gives it and who takes it
-- points of a map (thousandths) as a place of no thing: its spots, as an object's (B.ObjectSpots); nil
-- on a map with no size (an instance)
function P.pointsPlace(map, pts)
	local m = C.Map(map)
	if not (m and pts and #pts > 0) then return nil end
	local yd = {}
	for i, p in ipairs(pts) do yd[i] = { x = p.x / 1000 * m.w, y = p.y / 1000 * m.h } end
	return { spots = B.ObjectSpots(yd, T.WINDOW), areas = {} }
end
-- a row for a thing other players' records name (an NPC's or object's ID): its page when the book
-- holds it (an unseen entry for one only they saw), else its name alone
function P.claimThingRow(t, right, pmap, px, py)
	local key = t.npc and ("npc:" .. t.npc) or ("object:" .. t.object)
	local e = Store.entry(t.npc and "npc" or "object", t.npc or t.object)
	if not pmap then pmap, px, py = player() end
	if e then
		local here = pmap and e.maps[pmap]
		local it = P.thingRow(e, here and pmap or nil, here and true or false, px, py)
		if right then it.prefix, it.right = right, join("  ", right, it.right) end
		return it
	end
	local c = t.npc and C.Claims.Npc(t.npc) or (t.object and C.Claims.Object(t.object))
	local name = (t.npc and C.NpcNamed(t.npc) and C.NpcName(t.npc)) or (c and c.name) or (t.npc and ("Creature %d"):format(t.npc) or ("Object %d"):format(t.object))
	return { key = "c" .. key, name = name, right = right or "", quiet = true, unseen = true, icon = NO_ICON }
end
-- a maker of the rows of things for one page's making (P.claimThingRow's, with right before its own
-- words): a thing several sections name (a creature in each way others' records say it drops an item
-- by) made once, each asker given its own copy; pace() before each, when the making is a job's
function P.thingRows(pace)
	local made, pmap, px, py = {}, player()
	return function(t, right)
		if pace then pace() end
		local key = t.npc and ("npc:" .. t.npc) or ("object:" .. t.object)
		local base = made[key]
		if not base then
			base = P.claimThingRow(t, nil, pmap, px, py)
			made[key] = base
		end
		local it = {}
		for k, v in pairs(base) do it[k] = v end
		if right then it.prefix, it.right = right, join("  ", right, it.right) end
		return it
	end
end
-- a thing's key -> its entry (an NPC's or object's), item ID or quest ID
function P.thingOf(key)
	local side, id = key:match("^(%a+):(%d+)$")
	id = tonumber(id)
	if side == "npc" or side == "object" then return Store.entryOf(key), side, id end
	return nil, side, id
end
function P.thingName(key)
	local e, side, id = P.thingOf(key)
	if e then return nameOf(e) end
	if side == "spell" then return P.spellName(id) end
	if side == "npc" then
		local last = C.SpellRecent.RecentOfCreature(id)[1]
		return last and last.name or C.NpcLabel(id) or ("Creature " .. id)
	end
	if side == "item" then return R.ItemName(id) or C.Claims.ItemName(id) or "An item" end
	if side == "quest" then return questTitle(id) or "A quest" end
	if side == "instance" then
		local inst = C.Claims.Instance(id)
		return (inst and inst.name) or ("Instance " .. id)
	end
	if side == "encounter" then
		return Fmt.encounterName(id)
	end
	if side == "faction" then return R.FactionName(id) or ("Faction " .. id) end
	if side == "recipe" then return C.Recipes[id][1] end
	if side == "credits" then return "Credits" end
	if side == "questknown" then return ("%s: how we know"):format(questTitle(id) or "A quest") end
	if P.LEVEL_SIDE[side] then
		local te = Store.entryOf(P.levelOwner(side, id))
		local named = te and nameOf(te) or "This"
		return ("%s: %s"):format(named, P.LEVEL_SIDE[side] == "loot" and "what it gives" or "how we know")
	end
	if side == "known" then return ("%s: how we know"):format(R.ItemName(id) or C.Claims.ItemName(id) or "An item") end
	if side == "learnhow" then return ("%s: how we know"):format(C.Recipes[id][1]) end
	if side == "teachers" then return ("%s: taught by"):format(C.Recipes[id][1]) end
	if P.GET_SIDE[side] then return ("%s: %s"):format(R.ItemName(id) or C.Claims.ItemName(id) or "An item", P.GET_LIST[P.GET_SIDE[side]]) end
	return "?"
end
-- a place's name, for the trail and the back prompt
function P.name(place)
	if place.kind == "home" then return "Home" end
	if place.kind == "chart" then return "Prices" end
	if place.kind == "link" then return place.name end
	if place.kind == "thing" then return place.name or P.thingName(place.key) end
	if place.kind == "map" then return "Map" end
	return place.name or "List"
end

-- Going in or across (player/research/compendium-breadcrumb-audit-2026-12-08.md, rules 1 and 2, the
-- player's pick of 2026-12-08). A level is a part of the page it is opened from: a thing's level (what
-- it gives, how we know, taught by, a way's list, Credits), the Prices, the Map.
local LEVEL_KEYS = { known = true, learnhow = true, teachers = true, questknown = true, credits = true }
function P.isLevel(place)
	if place.kind == "chart" or place.kind == "map" then return true end
	if place.kind == "list" then return false end
	if place.kind ~= "thing" then return false end
	local side = place.key:match("^(%a+):")
	return side ~= nil and (LEVEL_KEYS[side] or P.LEVEL_SIDE[side] or P.GET_SIDE[side]) ~= nil
end
-- a place's own path, its parents from Home (not itself): a zone's Home > Zones, its quests' and
-- haul's Home > Zones > the zone, a profession's line Home > Professions, its trainers Home >
-- Profession trainers, Home's doors and a record Home alone (no parent is invented)
function P.pathOf(place)
	local home = P.home()
	if place.kind == "home" then return {} end
	if place.kind == "list" then
		local browse = P.list("browse", nil, "Browse")
		local zones = P.list("zones", nil, "Zones")
		if place.set == "zones" or place.set == "spells" or place.set == "market" or place.set == "services" or place.set == "dungeons" then return { home, browse } end
		if place.set == "zone" then return { home, browse, zones } end
		if place.set == "zonequests" or place.set == "haulhere" then
			return { home, browse, zones, P.list("zone", place.arg, zoneName(place.arg)) }
		end
		if place.set == "recipes" then
			return place.arg and { home, browse, P.list("recipes", nil, "Professions") } or { home, browse }
		end
		if place.set == "haul" or place.set == "recording" then return { home, P.list("session", nil, "Session") } end
		if place.set == "profession" then
			local pick = FX.pick("profession")
			return { home, P.list("pick", "profession", pick and pick.name or "Profession trainers") }
		end
	end
	return { home }
end
-- a door from the page shown to a place: "in" (the trail grows) from Home, to a level of the page,
-- from a List to a row of it, from a Map of a List to its pins, and to a List from
-- its own parent; else "across" (a new trail at the place's own path)
function P.door(from, to)
	if from.kind == "home" or P.isLevel(to) then return "in" end
	if to.kind == "list" then
		local path = P.pathOf(to)
		return path[#path] and path[#path].id == from.id and "in" or "across"
	end
	local list = from.kind == "map" and from.from and from.from.place or from
	if list.kind == "home" or (list.kind == "list" and not P.isLevel(list)) then return "in" end
	return "across"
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
P.byDistance, P.byName = byDistance, byName
-- maps of a quest's places ({ [map] = points }) as rows named name, one a map in its zone's name
-- order: the zone's name at the right, its spots in the preview, a door to the zone's list
function P.placeRows(prefix, maps, name, atlas)
	local out = {}
	for map, pts in pairs(maps) do
		out[#out + 1] = { key = prefix .. map, name = name, right = zoneName(map), map = map, placed = P.pointsPlace(map, pts),
			atlas = atlas, dest = WC.Row.Place(P.list("zone", map, zoneName(map))) }
	end
	table.sort(out, function(a, b) return a.right < b.right or (a.right == b.right and a.key < b.key) end)
	return out
end
P.levelKey = levelKey
