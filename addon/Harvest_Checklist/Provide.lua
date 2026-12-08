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
		for id, e in pairs(book().npcs) do
			for _, w in ipairs(e.vendor and e.vendor.rows or {}) do
				if w.item == item then add({ type = "vendor", npc = id }) break end
			end
		end
		local ci = C.Claims.Item(item)
		for _, npc in ipairs(ci and ci.vendors or {}) do add({ type = "vendor", npc = npc }) end
		-- the corpses of ours that held it (Loot's tallies), then EG Link's, then Drop Tables'
		local D = C.Sources.Loot()
		for id in pairs(book().npcs) do
			local corpses = D and D.Corpses and D.Corpses(id)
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
