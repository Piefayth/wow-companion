-- The Compendium as the companion's capabilities (Core's Engine.lua, Capabilities), the companion's
-- source of places, which Errands, Loot's names and the agents read: where a thing
-- stands, who sells or drops an item, the nearest service and a search of things by name, title,
-- role or zone, all from what the Compendium holds: Harvest's records and other players' claims
-- (Claims.lua), never a database's (the player, 2026-12-05: no database whose private-server data
-- cannot be told apart, CLAUDE.md). A thing's place is the Compendium's
-- own (BookStore.placeOf: T.Places for a creature Harvest saw, where an object was opened from,
-- where other players stood at it or saw it die): its spots, else the middle of its area or of
-- where it roams. A creature whose place is not solved yet is asked of the solver, which works in
-- the background (Store.wake), and answers once solved: callers ask again (Errands does, as the
-- player moves).
--   itemSource.npc(id), .object(id) -> { name, faction ("A", "H", nil for both or not known),
--       spawns = { { map, x, y }, ... } } (x, y 0-100) | nil
--   itemSource.sources(itemID) -> acquisition records by method, source and conditions. Counts name their denominator.
--   itemSource.npcName(id) -> the creature's name (the game's, else EG Link's players') | nil
--   compendium.questName(id) -> a quest's title: the game's (asked for, when it has not sent it),
--       else the one other players' games were sent (EG Link's) | nil
--   nav.nearest(kind, line) -> { name, npc | object, map, x, y } | nil: the nearest thing that
--       answers the need (the Compendium's needs: auction, bank, mailbox, flight, innkeeper, stable,
--       repair, class; trainer, with line a profession's skill line as other players' lessons
--       record it; vendor), on the player's continent first
--   nav.find{ kind = "npc"|"object"|"quest", name =, title =, role =, zone =, any =, max = } ->
--       places nearest first, each { kind, id, name, title, map, zone, x, y, yards }: every field
--       given is a plain case-insensitive part of the thing's name, its title, one of its roles
--       (a service's name, "vendor", "trainer", "repair", "trainer:<skill line>") or a zone it is
--       known in; a quest's places are its givers'. The other faction's are left out unless `any`.
local C = HarvestChecklist
local B = C.Book
local R = C.Game

local Fmt, Store, FX, MK = C.BookFormat, C.BookStore, C.BookIndex, C.BookMarket
local P, List, Map = C.BookPlaces, C.BookListModel, C.BookMap
local Item, Loot, Recipe, Zone = C.BookItemModel, C.BookLootModel, C.BookRecipeModel, C.BookZoneModel
-- A cold lookup can read a packed claim before the book's background index reaches it.
local function entity(kind, id)
	local b = Store.book
	local e = (kind == "npc" and b.npcs or b.objects)[id]
	if e then return e end
	local claim = (kind == "npc" and C.Claims.Npc or C.Claims.Object)(id)
	return claim and B.Claim(B.Facts(), kind, id, claim)
end
local keyOf = Fmt.keyOf

-- where e stands on map: its spots (0-100), else the middle of its place; asks the solver for a
-- creature's place not solved yet
local function spotsOn(e, map, out)
	local m = C.Map(map)
	if not m then return end
	local placed, pending = Store.placeOf(e, map)
	if pending then Store.wake() end
	if not placed then return end
	local list = placed.spots
	if #list == 0 then list = { B.Middle(placed) } end
	for _, s in ipairs(list) do
		out[#out + 1] = { map = map, x = s.x / m.w * 100, y = s.y / m.h * 100 }
	end
end
local function spotsOf(e)
	local out = {}
	for map in pairs(e.maps) do spotsOn(e, map, out) end
	return out
end

-- the sides a creature serves, as other players' records read its reaction to each (4 neutral and
-- above: it deals with them); nil when none says, or both
local function faction(e)
	local react = e.claims and e.claims.react
	if not react then return nil end
	local a, h = react.A and react.A >= 4, react.H and react.H >= 4
	if a and not h then return "A" end
	if h and not a then return "H" end
	return nil
end

-- A bulk filter can use a packed name without opening a new tooltip. Once
-- the game has named the NPC, that is the label returned to callers.
local function nameOf(e)
	local key = keyOf(e)
	if e.unseen and e.npc and e.claims and e.claims.name then return C.NpcLabel(e.npc,e.claims,true) end
	return Store.nameIn(key) or (e.unseen and e.claims and e.claims.name) or P.thingName(key)
end

-- The same samples answer both directions: what gave an item and what came from a creature.
local function lootSamples(item, npc, ci)
	local D = C.Sources.Loot()
	local out = D and D.LootSamples and D.LootSamples(item, npc) or {}
	local keys = npc and C.Claims.LootOf("npc", npc) or ci.loot
	for _, key in ipairs(keys or {}) do
		local l = C.Claims.Loot(key)
		for _, it in ipairs(l and l.items or {}) do
			if not item or it.item == item then
				for _, k in ipairs(Loot.itemWindowCounts(it.item, key, l, it)) do
					local row = { item = it.item, claimed = true, type = Loot.lootKind(l), key = key, group = l.group, questLoot = l.quest, quest = k.quest,
						spell = l.spell, harvest = l.harvest, luremaster = l.luremaster, drops = k.got.drops,
						of = k.windows, denominator = "windows", quantity = k.got.quantity, shared = k.got.shared,
						source = C.Claims.Source(l.build, "loot") }
					local side = l.side == "fishing" and "map" or l.side == "item" and "container" or l.side
					row[side] = l.id
					row.windowMaps = l.maps
					out[#out + 1] = row
				end
			end
		end
	end
	local function counted(id, items, of, denominator, method, group, maps)
		for _, it in ipairs(items) do
			if not item or it.item == item then
				out[#out + 1] = { type = method, npc = id, item = it.item, drops = it.drops, quantity = it.qty,
					of = of, denominator = denominator, group = group, sourceMaps = maps, claimed = true, source = C.Claims.DropSource() }
			end
		end
	end
	local one = npc and { npc }
	for _, id in ipairs(one or ci.dropped or {}) do
		local dt = C.Claims.Drops(id)
		if dt then
			counted(id, dt.solo.items, dt.solo.opened, "opened", "drop", false)
			counted(id, dt.items, dt.opened, "opened", "drop", nil, dt.maps)
		end
	end
	for _, id in ipairs(one or ci.skinned or {}) do
		local dt = C.Claims.Drops(id)
		if dt then counted(id, dt.skins, dt.skinned, "skinned", "skin", nil, dt.maps) end
	end
	return out
end

WC.Provide("itemSource", "Compendium", {
	npc = function(id)
		local e = entity("npc", id)
		if not e then return nil end
		return { name = C.NpcLabel(id), faction = faction(e), spawns = spotsOf(e) }
	end,
	object = function(id)
		local e = entity("object", id)
		if not e then return nil end
		return { name = nameOf(e), spawns = spotsOf(e) }
	end,
	sources = function(item)
		local b, ci = Store.book, C.Claims.Item(item) or {}
		local out = lootSamples(item, nil, ci)
		local function add(row) out[#out + 1] = row end
		local function vendor(npc, v, source)
			for _, w in ipairs(v and v.rows or {}) do
				if w.item == item then add({ type = "vendor", npc = npc, offer = w, source = source, at = v.time, standing = v.reaction, character = v.by }) end
			end
		end
		for _, e in ipairs(FX.byItem[item] or {}) do
			if e.npc then vendor(e.npc, e.vendor, "Harvest") end
		end
		for _, npc in ipairs(ci.vendors or {}) do
			local v = C.Claims.Vendor(npc)
			if v then vendor(npc, v, C.Claims.Source(v.build, "vendors")) end
		end
		for quest, rec in pairs(b.quests) do
			for who, handin in pairs(rec.handin) do
				for _, field in ipairs({ "rewards", "choices" }) do
					local qty = handin[field] and handin[field][item]
					if qty then add({ type = "reward", quest = quest, choice = field == "choices", quantity = qty,
						character = who, at = handin.t, source = "Harvest reward window" }) end
				end
			end
		end
		for _, quest in ipairs(ci.rewards or {}) do
			local q = C.Claims.Quest(quest)
			for _, field in ipairs({ "items", "choices" }) do
				for _, reward in ipairs(q[field]) do
					if reward.item == item then add({ type = "reward", quest = quest, choice = field == "choices",
						quantity = reward.count, source = C.Claims.Source(q.build, "quests.enUS") }) end
				end
			end
		end
		for _, m in ipairs(Recipe.makeWays(item)) do
			m.type, m.source = "recipe", "Client recipe"
			add(m)
		end
		return #out > 0 and out or nil
	end,
	npcName = C.NpcLabel,
}, { rank = 10 })

-- yards from the player to a spot on their continent, nil off it (the builtin nav's world frame)
local function yardsTo(nav, here, s)
	if not here then return nil end
	local c, a, b = nav.world(s.map, s.x, s.y)
	if not (c and c == here[1]) then return nil end
	return math.sqrt((a - here[2]) ^ 2 + (b - here[3]) ^ 2)
end
local function hereOf(nav)
	local c, a, b = nav.here()
	return c and { c, a, b } or nil
end
-- the nav capability's world frame (the builtin's), nil without it
local function worldNav() return WC.Has("nav", "world") and WC.Use("nav") or nil end
-- the nearest of places (each with its spots), on the player's continent first
local function nearestOf(list)
	local nav = worldNav()
	local here = nav and hereOf(nav)
	local best, bestYards
	for _, it in ipairs(list) do
		for _, s in ipairs(it.spots) do
			local y = nav and yardsTo(nav, here, s)
			if not best or (y and (not bestYards or y < bestYards)) then best, bestYards = { it = it, s = s }, y end
		end
	end
	return best, bestYards
end

-- the needs nav.nearest's kinds name (the Compendium's FX.PICKS by key), and the kinds asked of
-- the book's lists
local NEED = { auction = "auction", bank = "bank", mailbox = "mailbox", flight = "flight", innkeeper = "inn",
	stable = "stable", repair = "repair", class = "class" }
local LIST = { vendor = "vendor", trainer = "trainer" }
-- whether trainer e teaches a profession's skill line, as other players' lessons record it
local function teaches(e, line)
	local t = e.npc and C.Claims.Trainer(e.npc)
	for _, w in ipairs(t and t.rows or {}) do
		if w.skill == line then return true end
	end
	return false
end
local function answers(e, kind, line)
	if NEED[kind] then return FX.answers(e, FX.pick(NEED[kind])) == "yes" end
	if not LIST[kind] or not B.Holds(e, LIST[kind]) then return false end
	return line == nil or teaches(e, line)
end

-- a thing's words for find: its name, title, roles and zones
local function rolesOf(e)
	local out = {}
	for _, w in ipairs(B.Services(e)) do out[#out + 1] = (Fmt.SERVICE[w] or w):lower() end
	if B.Holds(e, "vendor") then out[#out + 1] = "vendor" end
	if B.Holds(e, "trainer") then out[#out + 1] = "trainer" end
	if B.Fact(e, "repair") or B.Claimed(e, "repair") then out[#out + 1] = "repair" end
	local t = e.npc and C.Claims.Trainer(e.npc)
	local lines = {}
	for _, w in ipairs(t and t.rows or {}) do
		if w.skill and w.skill > 0 and not lines[w.skill] then
			lines[w.skill] = true
			out[#out + 1] = "trainer:" .. w.skill
		end
	end
	return out
end
local function has(text, part) return part == nil or (text or ""):lower():find(part:lower(), 1, true) ~= nil end
local function hasAny(list, part)
	if part == nil then return true end
	for _, t in ipairs(list) do if has(t, part) then return true end end
	return false
end
local function zoneName(map)
	local info = R.MapInfo(map)
	return info and info.name or nil
end

WC.Provide("nav", "Compendium", {
	-- This character's actual flight-master charts, once the journal is read.
	-- Never substitute another character's chart or a world-map taxi icon.
	flightCharts = function()
		if not C.Ready() then return false end
		local b, charts = Store.book, {}
		for _,e in pairs(b.npcs) do
			if e.flights then
				local chart, other = Fmt.mineElseNewest(e.flights)
				if chart and not other and chart.node and chart.t then charts[#charts+1] = chart end
			end
		end
		return charts
	end,
	nearest = function(kind, line)
		local list = {}
		local function consider(e)
			if answers(e, kind, line) then list[#list + 1] = { e = e, spots = spotsOf(e) } end
		end
		if NEED[kind] and FX.claimsDone then
			for _, e in ipairs(FX.services[NEED[kind]] or {}) do consider(e) end
		else
			for _, t in ipairs({ Store.book.npcs, Store.book.objects }) do
				for _, e in pairs(t) do consider(e) end
			end
		end
		local best = nearestOf(list)
		if not best then return nil end
		local e = best.it.e
		return { name = nameOf(e), npc = e.npc, object = e.object, map = best.s.map, x = best.s.x, y = best.s.y }
	end,
	find = function(q)
		local kind = q.kind or "npc"
		local mine = R.PlayerFaction() == "Horde" and "H" or "A"
		local found = {}
		local function take(e, title)
			local side = faction(e)
			if side and side ~= mine and not q.any then return end
			local spots = {}
			for map in pairs(e.maps) do
				if has(zoneName(map), q.zone) then spotsOn(e, map, spots) end
			end
			if #spots > 0 then found[#found + 1] = { e = e, spots = spots, title = title } end
		end
		if kind == "quest" then
			for _, t in ipairs({ Store.book.npcs, Store.book.objects }) do
				for _, e in pairs(t) do
					local qs = {}
					for qid in pairs(e.offers) do qs[qid] = true end
					for qid in pairs(e.claims and e.claims.offers or {}) do qs[qid] = true end
					for qid in pairs(qs) do
						local title = P.thingName("quest:" .. qid)
						if has(title, q.name) then take(e, "starts " .. title) break end
					end
				end
			end
		else
			for id, e in pairs(kind == "object" and Store.book.objects or Store.book.npcs) do
				-- A recorded name still locates its NPC; the result displays the current name.
				if hasAny(rolesOf(e), q.role) and (has(nameOf(e), q.name) or (e.unseen and e.claims and has(e.claims.name, q.name))) then
					local title = e.npc and (C.NpcTitle(id) or (e.claims and e.claims.title)) or nil
					if has(title, q.title) then take(e, title) end
				end
			end
		end
		local nav = worldNav()
		local here = nav and hereOf(nav)
		local out = {}
		for _, f in ipairs(found) do
			local best, bestYards
			for _, s in ipairs(f.spots) do
				local y = nav and yardsTo(nav, here, s)
				if not best or (y and (not bestYards or y < bestYards)) then best, bestYards = s, y end
			end
			local e = f.e
			out[#out + 1] = { kind = e.npc and "npc" or "object", id = e.npc or e.object, name = nameOf(e),
				title = f.title, map = best.map, zone = zoneName(best.map), x = best.x, y = best.y, yards = bestYards }
		end
		table.sort(out, function(a, b)
			if (a.yards ~= nil) ~= (b.yards ~= nil) then return a.yards ~= nil end
			return (a.yards or 0) < (b.yards or 0) or (a.yards == b.yards and a.id < b.id)
		end)
		for i = #out, (q.max or 8) + 1, -1 do out[i] = nil end
		return out
	end,
}, { rank = 10 })

-- Shared map art capability for Core's WC.MapView (ErrandsRoute, Chat side panel).
WC.Provide("mapArt", "Compendium", {
	new = function(parent) return C.MapArt and C.MapArt.New(parent) or nil end,
	look = function() return C.MapArt and C.MapArt.LOOK or nil end,
	size = function(map) return C.Map and C.Map(map) or nil end,
	fusedColor = function(...) if C.MapArt then return C.MapArt.FusedColor(...) end end,
}, { rank = 10 })

-- Structured Compendium read-only summary for Core/Agent panels (Harvest vs Claims kept apart).
local function creatureSummary(id)
	local e = entity("npc", id)
	if not e then return nil end
	local nav = worldNav()
	local here = nav and hereOf(nav)
	local spots = spotsOf(e)
	for _, s in ipairs(spots) do
		s.zone = zoneName(s.map)
		s.yards = nav and yardsTo(nav, here, s) or nil
	end
	table.sort(spots, function(a, b2)
		if (a.yards ~= nil) ~= (b2.yards ~= nil) then return a.yards ~= nil end
		return (a.yards or 0) < (b2.yards or 0)
	end)
	local function offers(kind, claim, dataset)
		local out = {}
		for _, list in ipairs({ e[kind] or false, claim or false }) do
			for _, row in ipairs(list and list.rows or {}) do
				local r = {}
				for k, v in pairs(row) do r[k] = v end
				r.claimed = list == claim
				r.source = r.claimed and C.Claims.Source(row.build or list.build, dataset) or "Harvest"
				r.standing, r.at, r.character = list.reaction, list.time, list.by
				out[#out + 1] = r
			end
		end
		return out
	end
	local quests, seenQ = {}, {}
	local function addQ(qid, role, cl)
		if seenQ[qid] then return end
		seenQ[qid] = true
		quests[#quests + 1] = { id = qid, role = role, claimed = cl,
			title = P.thingName("quest:" .. qid) or ("Quest " .. qid) }
	end
	for qid in pairs(e.offers or {}) do addQ(qid, "offer", false) end
	for qid in pairs(e.handins or {}) do addQ(qid, "take", false) end
	for qid in pairs(e.claims and e.claims.offers or {}) do addQ(qid, "offer", true) end
	for qid in pairs(e.claims and e.claims.takes or {}) do addQ(qid, "take", true) end
	local svcs = {}
	for _, w in ipairs(B.Services(e)) do
		svcs[#svcs + 1] = (Fmt.SERVICE[w]) or w
	end
	if B.Fact(e, "repair") or B.Claimed(e, "repair") then svcs[#svcs + 1] = "Repair" end
	local c = e.claims
	local dt = c and c.drops
	local encounters, encKills, instPlace, encSpots = {}, 0, nil, {}
	if C.Claims and C.Claims.BossEncounters then
		for _, eid in ipairs(C.Claims.BossEncounters(id)) do
			local enc = C.Claims.Encounter and C.Claims.Encounter(eid)
			if enc then
				local inst = enc.map and C.Claims.Instance and C.Claims.Instance(enc.map)
				local pname = inst and inst.name or nil
				if not instPlace and pname then instPlace = pname end
				if (enc.kills or 0) > encKills then encKills = enc.kills end
				for _, sp in ipairs(Fmt.pullSpots(enc)) do encSpots[#encSpots + 1] = sp end
				encounters[#encounters + 1] = {
					id = eid, name = Fmt.encounterName(eid),
					map = enc.map, instance = pname, kills = enc.kills, pulls = enc.pulls, runs = enc.runs,
				}
			end
		end
	end
	local egWindows = 0
	if C.Claims and C.Claims.LootOf then
		for _, key in ipairs(C.Claims.LootOf("npc", id)) do
			local l = C.Claims.Loot(key)
			if l and not l.spell and (l.windows or 0) > 0 then egWindows = egWindows + l.windows end
		end
	end
	local mapPlace = spots[1] and spots[1].zone
	if not mapPlace then
		for map in pairs(e.maps or {}) do
			mapPlace = zoneName(map)
			if mapPlace then break end
		end
	end
	local claimedLevel = (c and c.lo and { lo = c.lo, hi = c.hi or c.lo })
		or (dt and dt.lo and { lo = dt.lo, hi = dt.hi or dt.lo }) or nil
	local claimedKills = (dt and (dt.kills or 0) > 0 and dt.kills) or (encKills > 0 and encKills) or nil
	local claimedWindows = (egWindows > 0 and egWindows) or (dt and (dt.opened or 0) > 0 and dt.opened) or nil
	local claimedPlace = instPlace or (e.unseen and mapPlace) or nil
	-- a boss's places are its encounters' pull spots, others' records beside Harvest's own spots
	local claimedSpots = #encSpots > 0 and encSpots or nil
	local claimed = (claimedLevel or claimedKills or claimedWindows or claimedPlace or claimedSpots) and {
		level = claimedLevel, kills = claimedKills, windows = claimedWindows, place = claimedPlace, spots = claimedSpots,
	} or nil
	-- where it is, said one way (Fmt.placeWords): Harvest's spots, else its encounters' pulls
	local placeSpots = spots[1] and spots or claimedSpots
	return {
		kind = "npc", id = id, key = "npc:" .. id,
		where = Fmt.placeWords(placeSpots) or (not e.unseen and mapPlace) or claimedPlace,
		away = placeSpots and placeSpots[1] and placeSpots[1].yards or nil,
		name = nameOf(e) or C.NpcLabel(id) or ("NPC " .. id),
		title = C.NpcTitle and (C.NpcTitle(id) or (e.claims and e.claims.title)) or nil,
		word = B.Word(e),
		atlas = Fmt.entryAtlas(e),
		unseen = e.unseen == true,
		level = e.level,
		class = e.class,
		kills = e.kills or 0,
		corpses = e.corpses or 0,
		place = not e.unseen and mapPlace or nil,
		claimed = claimed,
		encounters = encounters,
		services = svcs,
		spots = spots,
		wares = offers("vendor", C.Claims.Vendor(id), "vendors"),
		lessons = offers("trainer", C.Claims.Trainer(id), "trainers"),
		quests = quests,
		drops = lootSamples(nil, id),
	}
end

local function objectSummary(id)
	local e = entity("object", id)
	if not e then return nil end
	local nav = worldNav()
	local here = nav and hereOf(nav)
	local spots = spotsOf(e)
	for _, s in ipairs(spots) do
		s.zone = zoneName(s.map)
		s.yards = nav and yardsTo(nav, here, s) or nil
	end
	local gave = {}
	for iid, n in pairs(e.gave or {}) do gave[#gave + 1] = { item = iid, count = n } end
	table.sort(gave, function(a, b2) return a.count > b2.count end)
	return {
		kind = "object", id = id, key = "object:" .. id,
		name = nameOf(e) or ("Object " .. id),
		word = B.Word(e),
		unseen = e.unseen == true,
		opened = e.opened or 0,
		gather = e.gather,
		spots = spots,
		gave = gave,
	}
end

local function questSummary(id)
	local givers, turnins, spots = {}, {}, {}
	local who, offers = C.Sources.CharacterID(), {}
	local q = C.Claims.Quest(id)
	local function location(list, role, kind, eid, e, claimed)
		local name = e and nameOf(e) or (kind .. " " .. eid)
		local spot = e and spotsOf(e)[1]
		list[#list + 1] = { kind = kind, id = eid, name = name, spot = spot, claimed = claimed, unseen = not e or e.unseen == true }
		if spot then spots[#spots + 1] = { map = spot.map, x = spot.x, y = spot.y, name = name, kind = kind, id = eid, role = role } end
	end
	for _, e in ipairs(FX.byQuest[id] or {}) do
		local eid, kind = e.npc or e.object, e.npc and "npc" or "object"
		local states = e.offers[id] or {}
		if states[who] then offers[#offers + 1] = { kind = kind, id = eid, state = states[who], at = e.offerAt[id][who] } end
		for _, state in pairs(states) do
			if state == "offer" then location(givers, "Starts", kind, eid, e, false) break end
		end
		if B.Takes(e, id) then location(turnins, "Ends", kind, eid, e, false) end
	end
	for _, side in ipairs({ { givers, "Starts", q and q.givers }, { turnins, "Ends", q and q.enders } }) do
		for _, ref in ipairs(side[3] or {}) do
			local kind, eid = ref.npc and "npc" or "object", ref.npc or ref.object
			location(side[1], side[2], kind, eid, entity(kind, eid), true)
		end
	end
	return {
		kind = "quest", id = id, key = "quest:" .. id,
		name = R.QuestTitle(id) or (P.thingName("quest:" .. id)) or ("Quest " .. id),
		givers = givers, turnins = turnins, spots = spots, offers = offers,
		prev = q and q.prev, next = q and q.next, source = q and C.Claims.Source(q.build, "quests.enUS"),
		alsoDone = C.Claims.AlsoDone(id), inLog = R.OnQuest(id), completed = R.QuestDone(id), currentOffer = R.CurrentOffer(id),
	}
end

local function zoneSummary(mapID)
	local count, seenCount = 0, 0
	for _, e in ipairs(FX.byMap[mapID] or {}) do
		if e.maps[mapID] then
			count = count + 1
			if not e.unseen then seenCount = seenCount + 1 end
		end
	end
	local walked = C.WalkedShare and C.WalkedShare(mapID) or nil
	return {
		kind = "zone", id = mapID, map = mapID, key = "zone:" .. mapID,
		name = zoneName(mapID) or ("Zone " .. mapID),
		known = count, seen = seenCount, walked = walked,
	}
end

-- Place geometry is expressed in the same map and yard coordinates the tab draws.
local function thingMap(kind, id, requested)
	local e = Store.entry(kind, id)
	local result = { marks = {}, areas = {}, name = e and nameOf(e) }
	local function loading(words, done, total)
		result.loading = { words = words, done = done, total = total }
		Store.wake()
	end
	if not C.Ready() then
		loading("Reading your journal", C.ReadProgress())
		C.Read()
		return result
	end
	if not e then return result end
	local here = Fmt.player()
	local map = requested or (here and e.maps[here] and here) or Fmt.lastMap(e)
	local isFused = Map.isFusedEntry(e, map)
	local m = map and (isFused or e.maps[map]) and C.Map(map)
	if not m then return result end
	result.map = map
	local placed, pending
	if not isFused then placed, pending = Store.placeOf(e, map) end
	if placed or isFused then
		local layers = { marks = {} }
		Map.placeLayers({ e = e, map = map, placed = placed }, layers, "panel")
		for i, pin in ipairs(layers.marks) do
			result.marks[i] = { x = pin.x / m.w * 100, y = pin.y / m.h * 100, atlas = pin.atlas,
				lit = pin.lit, other = pin.other, key = "spot:" .. i, label = result.name }
		end
		if layers.fused then
			result.areas[#result.areas + 1] = {
				mw = m.w, mh = m.h,
				fused = layers.fused,
				fusedDim = layers.fusedDim,
				outline = layers.fused.shape and layers.fused.shape.outline,
				edgeColor = layers.fusedEdge,
				noEdge = not layers.fusedEdge,
			}
		end
		for _, layer in ipairs(layers.shapes) do
			result.areas[#result.areas + 1] = { mw = m.w, mh = m.h, fill = layer.shape.fill, outline = layer.shape.outline,
				fillColor = layer.fill, edgeColor = layer.edge, noEdge = not layer.edge }
		end
		local spot
		if layers.fused then
			if layers.marks[1] then
				spot = { x = layers.marks[1].x, y = layers.marks[1].y }
			elseif layers.fused.shape and C.Grid and C.Grid.ShapeBox then
				local b = C.Grid.ShapeBox(layers.fused.shape)
				if b then spot = { x = (b[1] + b[3]) / 2, y = (b[2] + b[4]) / 2 } end
			end
		elseif placed then
			spot = B.Middle(placed)
		end
		if spot then result.place = { map = map, x = spot.x / m.w * 100, y = spot.y / m.h * 100, name = result.name } end
		if layers.waiting then loading((placed and placed.moved) and "Finding where it walks" or "Finding its ground") end
	elseif pending then loading("Finding where it stands") end
	return result
end

-- Minimal standings and faction-payout join (Harvest/Character.lua's rep records + live C_Reputation + EG Link turn_ins/creatures.rep).
local function standingsSummary(factionId)
	local b = Store.book
	local reps = b and b.reps or {}
	local function forOne(fid)
		local harvest = {}
		for char, per in pairs(reps) do
			if per[fid] then harvest[char] = per[fid] end
		end
		local live = R.FactionStanding and R.FactionStanding(fid) or nil
		if not live and not next(harvest) then return nil end
		return { faction = fid, name = (live and live.name) or R.FactionName(fid), live = live, harvest = harvest }
	end
	if factionId then return forOne(factionId) end
	local seen, out = {}, {}
	for _, per in pairs(reps) do
		for fid in pairs(per) do
			if not seen[fid] then
				seen[fid] = true
				out[fid] = forOne(fid)
			end
		end
	end
	return out
end

local function factionSummary(factionId)
	local st = standingsSummary(factionId)
	local fr = C.Claims and C.Claims.FactionRep and C.Claims.FactionRep(factionId)
	if not (st or fr) then return nil end
	local quests, creatures = {}, {}
	for _, qid in ipairs(fr and fr.quests or {}) do
		local ti = C.Claims.TurnIn and C.Claims.TurnIn(qid)
		quests[#quests + 1] = { quest = qid, obs = ti and ti.obs or {}, rewards = ti and ti.rewards or {} }
	end
	for _, nid in ipairs(fr and fr.creatures or {}) do
		local cp = C.Claims.CreaturePay and C.Claims.CreaturePay(nid)
		creatures[#creatures + 1] = { npc = nid, rep = cp and cp.rep or {} }
	end
	return { kind = "faction", id = factionId, key = "faction:" .. factionId,
		name = (st and st.name) or R.FactionName(factionId) or ("Faction " .. factionId),
		standing = st, quests = quests, creatures = creatures }
end

local function encounterSummary(id)
	local enc = C.Claims.Encounter(id)
	if not enc then return nil end
	local inst = enc.map and C.Claims.Instance(enc.map)
	return {
		kind = "encounter", id = id, key = "encounter:" .. id,
		name = Fmt.encounterName(id),
		map = enc.map,
		place = inst and inst.name or nil,
		kills = enc.kills or 0,
		pulls = enc.pulls or 0,
		runs = enc.runs or 0,
		bosses = enc.bosses,
		spots = Fmt.pullSpots(enc),
		where = Fmt.placeWords(Fmt.pullSpots(enc)) or (inst and inst.name) or nil,
	}
end

local function instanceSummary(mapId)
	local inst = C.Claims and C.Claims.Instance and C.Claims.Instance(mapId)
	if not inst then return nil end
	return {
		kind = "instance", id = mapId, key = "instance:" .. mapId,
		name = inst.name or ("Instance " .. mapId),
		encounters = inst.encounters or {},
	}
end

WC.Provide("compendium", "Compendium", {
	map = thingMap,
	thing = function(kind, id)
		local num = tonumber(id)
		if kind == "npc" and num then return creatureSummary(num) end
		if kind == "object" and num then return objectSummary(num) end
		if kind == "quest" and num then return questSummary(num) end
		if kind == "zone" and num then return zoneSummary(num) end
		if kind == "faction" and num then return factionSummary(num) end
		if kind == "encounter" and num then return encounterSummary(num) end
		if kind == "instance" and num then return instanceSummary(num) end
		if kind == "spell" and num then
			local tip = C.BookSpellModel.tip(num)
			return { kind = "spell", id = num, key = "spell:" .. num, name = tip[1].left, icon = tip.icon, tip = tip }
		end
		if kind == "item" and num then
			local src = WC.Has("itemSource", "sources") and WC.Use("itemSource")
			return {
				kind = "item", id = num, key = "item:" .. num,
				name = WC.ItemName(num) or ("Item " .. num),
				icon = R.ItemIcon(num),
				sources = src and src.sources and src.sources(num) or {},
			}
		end
		return nil
	end,
	zone = function(mapID) return tonumber(mapID) and zoneSummary(tonumber(mapID)) or nil end,
	zoneName = zoneName,
	questName = function(id) return tonumber(id) and Fmt.questTitle(tonumber(id)) or nil end,
	bankState = MK.bankState,
	travel = function(map)
		map = tonumber(map)
		if not map then return nil end
		if C.Sources.TravelWaits() then C.Sources.LoadTravel() end
		local facts = Zone.travelOn(map)
		facts.pending = not C.Ready() or C.Sources.TravelWaits()
		facts.walked = C.WalkedShare and C.WalkedShare(map)
		facts.hostiles = {}
		for _, e in ipairs(FX.byMap[map] or {}) do
			if e.npc and e.maps[map] and not e.unseen and B.Standing(e) == "hostile" then
				facts.hostiles[#facts.hostiles + 1] = { npc = e.npc, lastSeen = e.maps[map] }
			end
		end
		return facts
	end,
	standings = standingsSummary,
	faction = function(id) return tonumber(id) and factionSummary(tonumber(id)) or nil end,
}, { rank = 10 })

-- Shared WC.Pages provider: renders Compendium's own places (things, zones, lists,
-- Home, price charts) in the shared page language so the Chat side panel browses the exact same
-- hyperlinked application pages as the Compendium tab.
if WC.Pages and WC.Pages.Register then
	local S = WC.Style
	local LIST_TITLES = {
		nearby = "Nearby", todo = "To do", zones = "Zones",
		recipes = "Professions", spells = "Spells", market = "Market", haul = "Haul",
	}
	local CHART_SPANS = {
		{ key = "24h", name = "24h", sec = 86400 },
		{ key = "7d",  name = "7d",  sec = 7 * 86400 },
		{ key = "30d", name = "30d", sec = 30 * 86400 },
		{ key = "all", name = "All", sec = nil },
	}
	local function spanSecOf(key)
		for _, sp in ipairs(CHART_SPANS) do if sp.key == key then return sp.sec end end
		return 7 * 86400
	end

	local function placeFromParsed(parsed)
		if parsed.kind == "thing" then
			return P.thing(parsed.sub == "item" and parsed.itemID and ("item:" .. parsed.itemID) or parsed.raw)
		end
		if parsed.kind == "zone" then
			local z = parsed.arg
			local title = type(z) == "number" and (zoneName(z) or ("Zone " .. z)) or "Place not recorded"
			return P.list("zone", z, title)
		end
		if parsed.kind == "home" then return P.home() end
		if parsed.kind == "chart" then return P.chart(parsed.arg, parsed.sub) end
		if parsed.kind == "list" then
			local set, arg = parsed.sub, parsed.arg
			if set == "haul" and arg then
				local z = tonumber(arg)
				return P.list("haulhere", z or arg, z and ((zoneName(z) or ("Zone " .. z)) .. ": your haul") or "Haul")
			end
			if set == "pick" then
				local pk = FX.pick(arg)
				return P.list("pick", arg, pk and pk.name or tostring(arg or "Pick"))
			end
			if set == "recipes" and arg then
				local line = tonumber(arg)
				return P.list("recipes", line or arg, (line and R.SkillLineName and R.SkillLineName(line)) or "Professions")
			end
			if set == "profession" and arg then
				local line = tonumber(arg)
				local name = line and R.SkillLineName and R.SkillLineName(line)
				return P.list("profession", line or arg, name and (name .. " trainers") or "Trainers")
			end
			if set == "zonequests" and arg then
				local z = tonumber(arg)
				return P.list("zonequests", z or arg, z and ((zoneName(z) or ("Zone " .. z)) .. ": quests") or "Quests")
			end
			if set == "section" and arg then
				local key, label = tostring(arg):match("^(.-)|(.*)$")
				local title = (key and P.thingName(key) or "Section") .. (label and (": " .. label) or "")
				return P.list("section", arg, title)
			end
			return P.list(set, arg, LIST_TITLES[set] or set)
		end
		return nil
	end

	local function spotFromBookRow(r)
		if r.placed and r.map then
			local m = C.Map(r.map)
			if m then
				local s = (r.placed.spots and r.placed.spots[1]) or B.Middle(r.placed)
				if s then return { map = r.map, x = s.x / m.w * 100, y = s.y / m.h * 100, name = r.name } end
			end
		end
		if r.e then
			local sp = spotsOf(r.e)
			if sp[1] then return { map = sp[1].map, x = sp[1].x, y = sp[1].y, name = r.name or nameOf(r.e) } end
		end
		return nil
	end

	local function attachVisuals(page, parsed, ctx, model)
		local kind, sub, arg = parsed.kind, parsed.sub, parsed.arg
		local num = parsed.itemID or tonumber(arg)
		if kind == "thing" and sub == "item" and num then
			local link = (ctx and ctx.link) or parsed.link or (R.ItemLink and R.ItemLink(num)) or ("item:" .. num)
			local tipLines = S and S.ItemTip and S.ItemTip(link)
			if tipLines and #tipLines > 0 then
				page.tip = { link = link, lines = tipLines }
				if ((ctx and ctx.link) or parsed.link) and tipLines[1] and tipLines[1].left then
					page.title = tipLines[1].left
				end
			end
		elseif kind == "thing" and (sub == "npc" or sub == "object") and num then
			local view = thingMap(sub, num)
			if view.map then page.map, page.placeSpot = view, view.place end
			if view.loading then
				page.hasLive, page.waiting = true, true
				if not view.map then page.lines[#page.lines + 1] = { loading = view.loading } end
			elseif #view.marks == 0 and #view.areas == 0 then
				-- where others' records put it when Harvest has no spot to draw (a boss's encounters' pulls)
				local where = sub == "npc" and Fmt.placeWords(Fmt.bossSpots(num))
				page.lines[#page.lines + 1] = where and { text = "Location", value = where }
					or { text = "Location", value = "No location recorded", kind = "dim" }
			end
		elseif kind == "thing" and sub == "quest" and num then
			local q = questSummary(num)
			local first = q and q.spots and q.spots[1]
			if first then
				page.placeSpot = { map = first.map, x = first.x, y = first.y, name = first.name }
				local marks = {}
				for i, sp in ipairs(q.spots) do
					if sp.map == first.map then
						marks[#marks + 1] = { x = sp.x, y = sp.y, atlas = sp.role == "Ends" and WC.Style.QUEST.ready or WC.Style.QUEST.offered,
							lit = i == 1, label = sp.name, key = "qspot:" .. i }
					end
				end
				page.map = { map = first.map, marks = marks }
			end
		elseif kind == "zone" and num then
			local z = zoneSummary(num)
			local mapSpec = { map = num, marks = {} }
			local loading
			if page.waiting or (model and model.claimsPending) then
				local words, done, total = "Finding where things stand", 0, 1
				if C.Ready and not C.Ready() then
					words = "Reading your journal"
					if C.ReadProgress then done, total = C.ReadProgress() end
				elseif not FX.claimsDone then
					words = "Reading players' records"
					local cl = FX.claims
					done, total = (cl and cl.n) or 0, math.max(1, (cl and cl.total) or 1)
				end
				loading = { words = words, done = done, total = math.max(1, total or 1) }
				mapSpec.loading = loading
			end
			page.map = mapSpec
			if z then
				page.lines[#page.lines + 1] = { kind = "head", text = "ZONE" }
				if z.walked then
					page.lines[#page.lines + 1] = { text = "Walked", value = ("%d%%"):format(math.floor(z.walked * 100 + 0.5)), progress = z.walked }
				end
				page.lines[#page.lines + 1] = { text = "Known", value = S.Count(z.known or 0) }
				page.lines[#page.lines + 1] = { text = "Seen by you", value = S.Count(z.seen or 0) }
			end
			if loading then
				page.lines[#page.lines + 1] = { loading = loading }
			end
		end
		return false
	end

	local function convertModel(model, parsed, place, ctx)
		local title = P.name(place)
		if title == "?" and parsed.kind == "thing" then
			local num = tonumber(parsed.arg)
			if parsed.sub == "npc" and num then
				title = (C.NpcLabel and C.NpcLabel(num)) or ("Creature " .. num)
			elseif parsed.sub == "object" and num then
				local cl = C.Claims and C.Claims.Object and C.Claims.Object(num)
				title = (cl and cl.name) or ("Object " .. num)
			end
		end
		local page = {
			address = parsed.raw,
			title = title,
			tab = "Compendium",
			lines = {},
			items = {},
			hasLive = (model.waiting == true) or (model.claimsPending == true),
			waiting = model.waiting == true,
		}
		if model.chips and #model.chips > 1 then
			page.views = model.chips
			page.viewKey = model.chip or model.chips[1].key
		end
		attachVisuals(page, parsed, ctx, model)
		local pendingLabel = nil
		local filled = 0
		local wantPart = ctx and ctx.part and ctx.part:lower() or nil
		local curSection = nil
		for i, r in ipairs(model.items or {}) do
			if place.set == "spells" and #page.items == FX.SHOWN then
				page.lines[#page.lines + 1] = { text = "Open Spells to search all " .. model.count }
				break
			end
			if r.heading then
				curSection = r.heading:lower()
				if not wantPart or curSection:find(wantPart, 1, true) then
					pendingLabel = r.heading:upper()
				else
					pendingLabel = nil
				end
			elseif r.kind ~= "field" and (not wantPart or not curSection or curSection:find(wantPart, 1, true)) then
				if r.resolve and (place.set == "spells" or filled < 40) then
					filled = filled + 1
					r = List.resolve(r)
				end
				if r.tip and parsed.sub == "spell" then
					page.tip = { link = parsed.raw, lines = r.tip }
					pendingLabel = nil
				elseif r.bars then
					local labels = { "Night (00–06)", "Morning (06–12)", "Afternoon (12–18)", "Evening (18–24)" }
					local wroteHead = false
					for b = 1, 4 do
						if (r.bars[b] or 0) > 0 then
							if pendingLabel and not wroteHead then
								page.lines[#page.lines + 1] = { kind = "head", text = pendingLabel }
								pendingLabel, wroteHead = nil, true
							end
							page.lines[#page.lines + 1] = { text = labels[b], value = S.Count(r.bars[b]) }
						end
					end
				elseif r.note and r.note ~= "" then
					if pendingLabel then page.lines[#page.lines + 1] = { kind = "head", text = pendingLabel }; pendingLabel = nil end
					if r.pending then
						page.hasLive, page.waiting = true, true
						local load = { words = r.note }
						if r.note == Item.CHECKING_LOCAL then
							if not C.Ready() then
								load.done, load.total = C.ReadProgress()
								C.Read()
							else
								load.done, load.total = FX.localItemProgress()
							end
						end
						page.lines[#page.lines + 1] = { loading = load }
					else
						page.lines[#page.lines + 1] = { text = r.note, kind = "dim" }
					end
				elseif r.name and r.name ~= "" then
					local right = r.right
					if (not right or right == "") and r.cols and #r.cols > 0 then
						right = table.concat(r.cols, "  ")
					end
					local detail = r.under
					if right and #right > 24 and not right:find("|T", 1, true) and (not detail or detail == "") then
						detail, right = right, nil
					end
					local toAddr = r.go and WC.Pages.FromPlace(r.go) or nil
					local spot = spotFromBookRow(r)
					local row = {
						key = r.key or ("book:" .. i),
						name = r.name,
						detail = detail,
						right = right,
						icon = r.atlas or r.icon,
						atlas = r.atlas ~= nil and true or false,
						mark = type(r.mark) == "table" and r.mark or (r.mark and S.GOLD or nil),
						dim = r.dim,
						spot = spot,
					}
					if toAddr then
						row.kind = "door"
						row.to = toAddr
					elseif r.action and r.action.macro then
						row.kind = "command"
						row.press = r.action
					end
					if spot then
						row.square = WC.Aim.Guide("Compendium", spot)
						if not page.placeSpot then page.placeSpot = spot end
					end
					if pendingLabel then row.label, pendingLabel = pendingLabel, nil end
					page.items[#page.items + 1] = row
				end
			end
		end
		if page.waiting or page.hasLive then
			if page.waiting and #page.lines == 0 and not (page.map and page.map.loading) then
				page.lines[1] = { loading = { words = "Reading records" } }
			end
			Store.wake()
		end
		return page
	end

	local entries = setmetatable({}, { __mode = "k" })
	WC.Pages.Register("compendium", {
		tab = "Compendium",
		build = function(parsed, ctx)
			local place = placeFromParsed(parsed)
			if not place then return nil end
			if parsed.kind == "thing" and (parsed.sub == "npc" or parsed.sub == "object") then
				Store.entry(parsed.sub, tonumber(parsed.arg))
			end
			local owner = ctx and ctx.owner
			local ent = owner and entries[owner]
			if not ent or ent.address ~= parsed.raw then
				ent = { address = parsed.raw }
				if owner then entries[owner] = ent end
			end
			ent.place, ent.filter = place, ctx and ctx.viewKey
			if owner then Item.retainWays(owner, place) end
			local model = List.of(ent)
			ent.order, ent.query, ent.shownRows = model.order, model.query, model.shownRows
			if not model then return nil end
			return convertModel(model, parsed, place, ctx)
		end,
		canTab = function()
			local Comp = C.Sources.Companion()
			return Comp ~= nil and (Comp.CanOpen and (Comp.CanOpen("compendium") or Comp.CanOpen("thing")) or Comp.ShowTab ~= nil)
		end,
		openTab = function(parsed, from)
			local Comp = C.Sources.Companion()
			if not Comp then return false end
			local place = placeFromParsed(parsed)
			if place and Comp.CanOpen and Comp.CanOpen("compendium", place) then
				Comp.Open("compendium", place, from)
				return true
			end
			local thingKey = parsed.sub == "item" and parsed.itemID and ("item:" .. parsed.itemID) or parsed.raw
			if parsed.kind == "thing" and Comp.CanOpen and Comp.CanOpen("thing", thingKey) then
				Comp.Open("thing", thingKey, from)
				return true
			end
			if Comp.ShowTab then Comp.ShowTab("Compendium"); return true end
			return false
		end,
	})

	WC.Pages.Register("chart", {
		tab = "Compendium",
		build = function(parsed, ctx)
			local id = parsed.arg
			local house = parsed.sub
			local mk = WC.Has("market", "item") and WC.Use("market")
			local reads = mk and mk.history and mk.history(id, house) or {}
			local m = mk and mk.item and mk.item(id, house)
			local spanKey = (ctx and ctx.viewKey) or "7d"
			local lines = mk and mk.lines and mk.lines(id, house) or {}
			local items = {
				{ kind = "door", key = "chart:item:" .. id, label = "ITEM", name = WC.ItemName(id) or ("Item " .. id),
					icon = R.ItemIcon(id), to = "item:" .. id },
			}
			local Comp = C.Sources.Companion()
			if Comp and Comp.CanOpen and Comp.CanOpen("buy", id) then
				items[#items + 1] = { kind = "door", key = "chart:buy:" .. id, name = "View listings",
					detail = "Counter", to = "counter:buy:" .. id }
			end
			return {
				address = parsed.raw,
				title = (WC.ItemName(id) or ("Item " .. id)) .. " Prices",
				tab = "Compendium",
				views = CHART_SPANS,
				viewKey = spanKey,
				chart = { reads = reads, line = m and m.normal or nil, span = spanSecOf(spanKey), words = "none" },
				lines = lines,
				items = items,
				hasLive = true,
			}
		end,
		canTab = function()
			local Comp = C.Sources.Companion()
			return Comp ~= nil and (Comp.CanOpen and (Comp.CanOpen("chart") or Comp.CanOpen("thing")) or Comp.ShowTab ~= nil)
		end,
		openTab = function(parsed, from)
			local Comp = C.Sources.Companion()
			if not Comp then return false end
			if Comp.CanOpen and Comp.CanOpen("chart", { item = parsed.arg, house = parsed.sub }) then
				Comp.Open("chart", { item = parsed.arg, house = parsed.sub }, from)
				return true
			end
			if Comp.CanOpen and Comp.CanOpen("thing", "item:" .. parsed.arg) then
				Comp.Open("thing", "item:" .. parsed.arg, from)
				return true
			end
			if Comp.ShowTab then Comp.ShowTab("Compendium"); return true end
			return false
		end,
	})
end
