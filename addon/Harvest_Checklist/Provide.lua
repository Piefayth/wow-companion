-- The Compendium as the companion's capabilities (Core's Engine.lua, Capabilities), the companion's
-- source of places, which Errands, Loot's names and the agents read: where a thing
-- stands, who sells or drops an item, the nearest service and a search of things by name, title,
-- role or zone, all from what the Compendium holds: Harvest's records and other players' claims
-- (Claims.lua), never a database's (the player, 2026-12-05: no database whose private-server data
-- cannot be told apart, CLAUDE.md). A thing's place is the Compendium's
-- own (BookTab's placeOf: T.Places for a creature Harvest saw, where an object was opened from,
-- where other players stood at it or saw it die): its spots, else the middle of its area or of
-- where it roams. A creature whose place is not solved yet is asked of the solver, which works in
-- the background (C.BookWork), and answers once solved: callers ask again (Errands does, as the
-- player moves).
--   itemSource.npc(id), .object(id) -> { name, faction ("A", "H", nil for both or not known),
--       spawns = { { map, x, y }, ... } } (x, y 0-100) | nil
--   itemSource.sources(itemID) -> { { type = "vendor", npc }, { type = "drop", npc, drops, of },
--       { type = "skin", npc, drops, of }, ... }: every vendor whose shop a read of ours or of other
--       players' holds it, and every creature whose corpses held it (Loot's tallies, EG Link's and
--       Drop Tables' counts: drops of of corpses)
--   itemSource.npcName(id) -> the creature's name (the game's, else EG Link's players') | nil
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

local function book() return C.BookFacts() end
local function keyOf(e) return e.npc and ("npc:" .. e.npc) or ("object:" .. e.object) end

-- where e stands on map: its spots (0-100), else the middle of its place; asks the solver for a
-- creature's place not solved yet
local function spotsOn(e, map, out)
	local m = C.Map(map)
	if not m then return end
	local placed, pending = C.BookPlaceOf(e, map)
	if pending then C.BookWork() end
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
	return C.BookFind.nameIn(key) or (e.unseen and e.claims and e.claims.name) or C.BookM.thingName(key)
end

WC.Provide("itemSource", "Compendium", {
	npc = function(id)
		local e = book().npcs[id]
		if not e then return nil end
		return { name = C.NpcLabel(id), faction = faction(e), spawns = spotsOf(e) }
	end,
	object = function(id)
		local e = book().objects[id]
		if not e then return nil end
		return { name = nameOf(e), spawns = spotsOf(e) }
	end,
	sources = function(item)
		local out, seen = {}, {}
		local function add(s)
			local k = s.type .. ":" .. s.npc
			if not seen[k] then
				seen[k] = true
				out[#out + 1] = s
			end
		end
		for _, e in ipairs(C.BookFind.byItem[item] or {}) do
			if e.npc then
				for _, w in ipairs(e.vendor and e.vendor.rows or {}) do
					if w.item == item then add({ type = "vendor", npc = e.npc }) break end
				end
			end
		end
		local ci = C.Claims.Item(item)
		for _, npc in ipairs(ci and ci.vendors or {}) do add({ type = "vendor", npc = npc }) end
		-- the corpses of ours that held it (Loot's tallies), then EG Link's, then Drop Tables'
		local D = C.Sources.Loot()
		for _, id in ipairs(D and D.Givers and D.Givers(item) or {}) do
			local corpses = D.Corpses and D.Corpses(id)
			local d = corpses and corpses.items[item]
			if d then add({ type = "drop", npc = id, drops = d.n, of = corpses.times }) end
		end
		-- (a lone corpse's, its quest's drops and a group's apart, as Loot's tallies are)
		for _, key in ipairs(ci and ci.loot or {}) do
			local l = C.Claims.Loot(key)
			if l and l.side == "npc" and not (l.spell or l.quest or l.group or l.harvest or l.luremaster) and l.windows > 0 then
				for _, it in ipairs(l.items) do
					if it.item == item then add({ type = "drop", npc = l.id, drops = it.drops, of = l.windows }) end
				end
			end
		end
		for _, way in ipairs({ { list = ci and ci.dropped, type = "drop", items = "items", of = "opened" },
			{ list = ci and ci.skinned, type = "skin", items = "skins", of = "skinned" } }) do
			for _, npc in ipairs(way.list or {}) do
				local dt = C.Claims.Drops(npc)
				for _, it in ipairs(dt and dt[way.items] or {}) do
					if it.item == item and (dt[way.of] or 0) > 0 then add({ type = way.type, npc = npc, drops = it.drops, of = dt[way.of] }) end
				end
			end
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
	if NEED[kind] then return C.BookFind.answers(e, C.BookFind.pick(NEED[kind])) == "yes" end
	if not LIST[kind] or not B.Holds(e, LIST[kind]) then return false end
	return line == nil or teaches(e, line)
end

-- a thing's words for find: its name, title, roles and zones
local function rolesOf(e)
	local out = {}
	for _, w in ipairs(B.Services(e)) do out[#out + 1] = (C.BookM.SERVICE[w] or w):lower() end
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
		local b, charts = book(), {}
		for _,e in pairs(b.npcs) do
			if e.flights then
				local chart, other = C.BookM.mineElseNewest(e.flights)
				if chart and not other and chart.node and chart.t then charts[#charts+1] = chart end
			end
		end
		return charts
	end,
	nearest = function(kind, line)
		local list = {}
		for _, t in ipairs({ book().npcs, book().objects }) do
			for _, e in pairs(t) do
				if answers(e, kind, line) then list[#list + 1] = { e = e, spots = spotsOf(e) } end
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
			for _, t in ipairs({ book().npcs, book().objects }) do
				for _, e in pairs(t) do
					local qs = {}
					for qid in pairs(e.offers) do qs[qid] = true end
					for qid in pairs(e.claims and e.claims.offers or {}) do qs[qid] = true end
					for qid in pairs(qs) do
						local title = C.BookM.thingName("quest:" .. qid)
						if has(title, q.name) then take(e, "starts " .. title) break end
					end
				end
			end
		else
			for id, e in pairs(kind == "object" and book().objects or book().npcs) do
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
local shapeCache = setmetatable({}, { __mode = "k" })
local function cachedGeom(G, sh, needFill, needEdge)
	local c = shapeCache[sh]
	if not c then c = {}; shapeCache[sh] = c end
	if needFill and c.traps == nil then c.traps = G.Fill(sh) or false end
	if needEdge and c.outlines == nil then c.outlines = G.Outline(sh) or false end
	return c.traps or nil, c.outlines or nil
end

WC.Provide("mapArt", "Compendium", {
	new = function(parent) return C.MapArt and C.MapArt.New(parent) or nil end,
	look = function() return C.MapArt and C.MapArt.LOOK or nil end,
	size = function(map) return C.Map and C.Map(map) or nil end,
	shapes = function(kind, id, mapID)
		local b = book()
		local e = kind == "npc" and (b and b.npcs and b.npcs[id])
			or kind == "object" and (b and b.objects and b.objects[id])
			or nil
		if not (e and mapID) then return nil end
		local placed, pending = C.BookPlaceOf(e, mapID)
		if pending then C.BookWork() end
		if not placed then return nil end
		local G, LOOK = C.Grid, C.MapArt and C.MapArt.LOOK
		if not (G and LOOK) then return nil end
		local shapes = {}
		local function add(sh, fill, edge)
			if not sh then return end
			local traps, outlines = cachedGeom(G, sh, fill ~= nil, edge ~= nil)
			shapes[#shapes + 1] = {
				shape = sh,
				fill = fill,
				edge = edge,
				traps = traps,
				outlines = outlines,
			}
		end
		if placed.apart then
			local f, ed = LOOK.area, LOOK.areaEdge
			if placed.claimed then
				f = { f[1], f[2], f[3], (f[4] or 1) / 2 }
				ed = { ed[1], ed[2], ed[3], (ed[4] or 1) / 2 }
			end
			add(placed.apart, f, ed)
		end
		if placed.weak then
			local wk = LOOK.weak
			local fade = math.min(1, math.floor(math.pi * ((G.SETTING + 20) / G.SHAPE) ^ 2) / math.max(1, placed.weak.n or 1)) ^ 0.5
			add(placed.weak, { wk[1], wk[2], wk[3], (wk[4] or 1) * fade }, nil)
		end
		if placed.sure then
			add(placed.sure, LOOK.roam, LOOK.roamEdge)
		end
		return { shapes = shapes, moved = placed.moved and true or false, claimed = placed.claimed and true or false }
	end,
}, { rank = 10 })

-- Structured Compendium read-only summary for Core/Agent panels (Harvest vs Claims kept apart).
local function creatureSummary(id)
	local b = book()
	local e = b and b.npcs and b.npcs[id]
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
	local wares, seenWare = {}, {}
	for _, w in ipairs(e.vendor and e.vendor.rows or {}) do
		if w.item and not seenWare[w.item] then
			seenWare[w.item] = true
			wares[#wares + 1] = { item = w.item, price = w.price, stack = w.stack, claimed = false }
		end
	end
	local cv = C.Claims and C.Claims.Vendor and C.Claims.Vendor(id)
	for _, w in ipairs(cv and cv.rows or {}) do
		if w.item and not seenWare[w.item] then
			seenWare[w.item] = true
			local p
			for st = 4, 8 do if w.cost and (w.cost[st] or 0) > 0 then p = p and math.min(p, w.cost[st]) or w.cost[st] end end
			wares[#wares + 1] = { item = w.item, price = p, stack = w.stack, claimed = true }
		end
	end
	local quests, seenQ = {}, {}
	local function addQ(qid, role, cl)
		if seenQ[qid] then return end
		seenQ[qid] = true
		quests[#quests + 1] = { id = qid, role = role, claimed = cl,
			title = C.BookM and C.BookM.thingName("quest:" .. qid) or ("Quest " .. qid) }
	end
	for qid in pairs(e.offers or {}) do addQ(qid, "offer", false) end
	for qid in pairs(e.handins or {}) do addQ(qid, "take", false) end
	for qid in pairs(e.claims and e.claims.offers or {}) do addQ(qid, "offer", true) end
	for qid in pairs(e.claims and e.claims.takes or {}) do addQ(qid, "take", true) end
	local drops, seenDrop = {}, {}
	local D = C.Sources and C.Sources.Loot and C.Sources.Loot()
	local corpses = D and D.Corpses and D.Corpses(id)
	if corpses and corpses.items then
		for iid, d in pairs(corpses.items) do
			seenDrop[iid] = true
			drops[#drops + 1] = { item = iid, drops = d.n, of = corpses.times, claimed = false }
		end
	end
	local dt = C.Claims and C.Claims.Drops and C.Claims.Drops(id)
	for _, it in ipairs(dt and dt.items or {}) do
		if it.item and not seenDrop[it.item] and (dt.opened or 0) > 0 then
			seenDrop[it.item] = true
			drops[#drops + 1] = { item = it.item, drops = it.drops, of = dt.opened, claimed = true }
		end
	end
	table.sort(drops, function(a, b2)
		local ra = (a.of and a.of > 0) and (a.drops / a.of) or 0
		local rb = (b2.of and b2.of > 0) and (b2.drops / b2.of) or 0
		return ra > rb
	end)
	local svcs = {}
	for _, w in ipairs(B.Services(e)) do
		svcs[#svcs + 1] = (C.BookM and C.BookM.SERVICE and C.BookM.SERVICE[w]) or w
	end
	if B.Fact(e, "repair") or B.Claimed(e, "repair") then svcs[#svcs + 1] = "Repair" end
	return {
		kind = "npc", id = id, key = "npc:" .. id,
		name = nameOf(e) or C.NpcLabel(id) or ("NPC " .. id),
		title = C.NpcTitle and (C.NpcTitle(id) or (e.claims and e.claims.title)) or nil,
		word = B.Word(e),
		unseen = e.unseen == true,
		level = e.level,
		class = e.class,
		kills = e.kills or 0,
		corpses = e.corpses or 0,
		services = svcs,
		spots = spots,
		wares = wares,
		quests = quests,
		drops = drops,
	}
end

local function objectSummary(id)
	local b = book()
	local e = b and b.objects and b.objects[id]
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
	for _, e in ipairs(C.BookFind.byQuest[id] or {}) do
		local claims = e.claims or {}
		local gives = e.offers[id] or (claims.offers and claims.offers[id])
		local takes = B.Takes(e, id) or (claims.takes and claims.takes[id])
		if gives or takes then
			local spot = spotsOf(e)[1]
			local entry = { kind = e.npc and "npc" or "object", id = e.npc or e.object,
				name = nameOf(e), spot = spot, unseen = e.unseen == true }
			local function add(list, role)
				list[#list + 1] = entry
				if spot then spots[#spots + 1] = { map = spot.map, x = spot.x, y = spot.y,
					name = entry.name, kind = entry.kind, id = entry.id, role = role } end
			end
			if gives then add(givers, "Starts") end
			if takes then add(turnins, "Ends") end
		end
	end
	return {
		kind = "quest", id = id, key = "quest:" .. id,
		name = R.QuestTitle(id) or (C.BookM and C.BookM.thingName("quest:" .. id)) or ("Quest " .. id),
		givers = givers, turnins = turnins, spots = spots,
	}
end

local function zoneSummary(mapID)
	local count, seenCount = 0, 0
	for _, e in ipairs(C.BookFind.byMap[mapID] or {}) do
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
	local e = C.BookFind.entry(kind, id)
	local result = { marks = {}, areas = {}, name = e and nameOf(e) }
	local function loading(words, done, total)
		result.loading = { words = words, done = done, total = total }
		C.BookWork()
	end
	if not C.Ready() then
		loading("Reading your journal", C.ReadProgress())
		C.Read()
		return result
	end
	if not e then return result end
	local here = C.BookState.player()
	local map = requested or (here and e.maps[here] and here) or C.BookState.lastMap(e)
	local m = map and e.maps[map] and C.Map(map)
	if not m then return result end
	result.map = map
	local placed, pending = C.BookPlaceOf(e, map)
	if placed then
		local layers = { marks = {} }
		C.BookState.UI.placeLayers({ e = e, map = map, placed = placed }, layers, "panel")
		for i, pin in ipairs(layers.marks) do
			result.marks[i] = { x = pin.x / m.w * 100, y = pin.y / m.h * 100, atlas = pin.atlas,
				lit = pin.lit, other = pin.other, key = "spot:" .. i, label = result.name }
		end
		for i, layer in ipairs(layers.shapes) do
			result.areas[i] = { mw = m.w, mh = m.h, fill = layer.shape.fill, outline = layer.shape.outline,
				fillColor = layer.fill, edgeColor = layer.edge, noEdge = not layer.edge }
		end
		local spot = B.Middle(placed)
		if spot then result.place = { map = map, x = spot.x / m.w * 100, y = spot.y / m.h * 100, name = result.name } end
		if layers.waiting then loading(placed.moved and "Finding where it walks" or "Finding its ground") end
	elseif pending then loading("Finding where it stands") end
	return result
end

WC.Provide("compendium", "Compendium", {
	map = thingMap,
	thing = function(kind, id)
		local num = tonumber(id)
		if kind == "npc" and num then return creatureSummary(num) end
		if kind == "object" and num then return objectSummary(num) end
		if kind == "quest" and num then return questSummary(num) end
		if kind == "zone" and num then return zoneSummary(num) end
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
	bankAge = function() return C.BookState and C.BookState.MK and C.BookState.MK.bankAge() or nil end,
}, { rank = 10 })

-- Shared WC.Pages provider: renders Compendium's own BookModels places (things, zones, lists,
-- Home, price charts) in the shared page language so the Chat side panel browses the exact same
-- hyperlinked application pages as the Compendium tab.
if WC.Pages and WC.Pages.Register then
	local S = WC.Style
	local LIST_TITLES = {
		nearby = "Nearby", todo = "To do", zones = "Zones",
		recipes = "Professions", market = "Market", haul = "Haul",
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
		local bs = C.BookState
		local P = bs and bs.P
		if not P then return nil end
		if parsed.kind == "thing" then return P.thing(parsed.raw) end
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
				local pk = bs.FX and bs.FX.pick and bs.FX.pick(arg)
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
				local title = (key and C.BookM and C.BookM.thingName(key) or "Section") .. (label and (": " .. label) or "")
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

	-- Keep every Style.List run icon-homogeneous (art icons vs atlas glyphs never mixed in one run).
	local function normalizeRuns(items)
		local i = 1
		while i <= #items do
			local j = i + 1
			while j <= #items and not items[j].label do j = j + 1 end
			local hasArt, hasGlyph = false, false
			for k = i, j - 1 do
				local ik = S and S.IconKind and S.IconKind(items[k].icon, items[k].atlas)
				if ik == "art" then hasArt = true elseif ik == "glyph" then hasGlyph = true end
			end
			if hasArt and hasGlyph then
				for k = i, j - 1 do items[k].icon, items[k].atlas = nil, nil end
			end
			i = j
		end
	end


	local function attachVisuals(page, parsed)
		local kind, sub, arg = parsed.kind, parsed.sub, parsed.arg
		local num = tonumber(arg)
		if kind == "thing" and sub == "item" and num then
			local link = R.ItemLink and R.ItemLink(num) or ("item:" .. num)
			local tipLines = S and S.ItemTip and S.ItemTip(link)
			if tipLines and #tipLines > 0 then page.tip = { link = link, lines = tipLines } end
		elseif kind == "thing" and (sub == "npc" or sub == "object") and num then
			local view = thingMap(sub, num)
			if view.map then page.map, page.placeSpot = view, view.place end
			if view.loading then
				page.hasLive, page.waiting = true, true
				if not view.map then page.lines[#page.lines + 1] = { loading = view.loading } end
			elseif #view.marks == 0 and #view.areas == 0 then
				page.lines[#page.lines + 1] = { text = "Location", value = "No location recorded", kind = "dim" }
			end
		elseif kind == "thing" and sub == "quest" and num then
			local q = questSummary(num)
			local first = q and q.spots and q.spots[1]
			if first then
				page.placeSpot = { map = first.map, x = first.x, y = first.y, name = first.name }
				local marks = {}
				for i, sp in ipairs(q.spots) do
					if sp.map == first.map then
						marks[#marks + 1] = { x = sp.x, y = sp.y, atlas = sp.role == "Ends" and "questturnin" or "questnormal",
							lit = i == 1, label = sp.name, key = "qspot:" .. i }
					end
				end
				page.map = { map = first.map, marks = marks }
			end
		elseif kind == "zone" and num then
			local z = zoneSummary(num)
			local mapSpec = { map = num, marks = {} }
			if page.waiting then
				local words, done, total = "Finding where things stand", 0, 1
				if C.Ready and not C.Ready() then
					words = "Reading your journal"
					if C.ReadProgress then done, total = C.ReadProgress() end
				elseif C.BookFind and not C.BookFind.claimsDone then
					words = "Reading players' records"
					local cl = C.BookFind.claims
					done, total = (cl and cl.n) or 0, math.max(1, (cl and cl.total) or 1)
				end
				mapSpec.loading = { words = words, done = done, total = math.max(1, total or 1) }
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
		end
		return false
	end

	local function convertModel(model, parsed, place, ctx)
		local M = C.BookM
		local title = M and M.name and M.name(place) or parsed.raw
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
			hasLive = model.waiting == true,
			waiting = model.waiting == true,
		}
		if model.chips and #model.chips > 1 then
			page.views = model.chips
			page.viewKey = model.chip or model.chips[1].key
		end
		attachVisuals(page, parsed)
		local pendingLabel = nil
		local filled = 0
		local wantPart = ctx and ctx.part and ctx.part:lower() or nil
		local curSection = nil
		for i, r in ipairs(model.items or {}) do
			if r.heading then
				curSection = r.heading:lower()
				if not wantPart or curSection:find(wantPart, 1, true) then
					pendingLabel = r.heading:upper()
				else
					pendingLabel = nil
				end
			elseif not r.box and (not wantPart or not curSection or curSection:find(wantPart, 1, true)) then
				if r.fill and filled < 40 then
					filled = filled + 1
					local fn = r.fill
					r.fill = nil
					pcall(fn, r)
				end
				if r.bars then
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
						if r.note == C.BookM.CHECKING_LOCAL then
							if not C.Ready() then
								load.done, load.total = C.ReadProgress()
								C.Read()
							else
								load.done, load.total = C.BookFind.localItemProgress()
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
					elseif r.secure then
						row.kind = "command"
						row.press = { words = r.name, macro = r.secure }
					elseif r.act then
						row.kind = "command"
						row.press = { words = r.actWords or r.name, fn = r.act }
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
		normalizeRuns(page.items)
		if page.waiting then
			if #page.lines == 0 and not (page.map and page.map.loading) then
				page.lines[1] = { loading = { words = "Reading records" } }
			end
			C.BookWork()
		end
		return page
	end

	WC.Pages.Register("compendium", {
		tab = "Compendium",
		build = function(parsed, ctx)
			local M = C.BookM
			local place = placeFromParsed(parsed)
			if not (M and M.of and place) then return nil end
			if parsed.kind == "thing" and (parsed.sub == "npc" or parsed.sub == "object") then
				C.BookFind.entry(parsed.sub, tonumber(parsed.arg))
			end
			if ctx and ctx.owner then M.retainWays(ctx.owner, place) end
			local ent = { place = place, filter = ctx and ctx.viewKey or nil }
			local model = M.of(ent)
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
			if parsed.kind == "thing" and Comp.CanOpen and Comp.CanOpen("thing", parsed.raw) then
				Comp.Open("thing", parsed.raw, from)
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
			local lines = {}
			lines[#lines + 1] = { kind = "head", text = (m and m.house and (m.house .. " MARKET") or "MARKET"):upper(),
				value = m and m.taken and S.Ago(m.taken) or nil }
			if m and m.floor then lines[#lines + 1] = { text = "Floor", value = S.Money(m.floor) } end
			if m and m.normal then lines[#lines + 1] = { text = "Usual", value = S.Money(m.normal) } end
			if m and m.sold then lines[#lines + 1] = { text = "Median sold", value = S.Money(m.sold) } end
			if m and m.listed and m.listed > 0 then
				lines[#lines + 1] = { text = "Listed", value = ("%s (%d)"):format(S.Count(m.listed), m.auctions or 0) }
			end
			if m and m.perDay and m.perDay > 0 then
				local rate = m.perDay >= 10 and S.Count(math.floor(m.perDay + 0.5)) or ("%.1f"):format(m.perDay)
				lines[#lines + 1] = { text = "Sold / day", value = rate }
			end
			if m and m.ladder and #m.ladder > 0 then
				lines[#lines + 1] = { kind = "head", text = "LADDER" }
				local maxC = 1
				for _, r in ipairs(m.ladder) do maxC = math.max(maxC, r.count) end
				for i, r in ipairs(m.ladder) do
					if i > 5 then break end
					lines[#lines + 1] = { text = S.Money(r.each), count = S.Count(r.count), bar = r.count / maxC }
				end
			end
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
