-- The loot record: what kills, skinning, gathering and fishing give, from the
-- player's own play, kept account wide in WowCompanionLootDB for the Compendium's
-- pages (a creature's drops, an object's, the Haul), the tooltips and the agents
-- (WowCompanion_LootText). It reads no event of the game:
-- Harvest watches the game and hands each of its records here (Harvest.On), a kill,
-- a corpse's result, a loot window's source, a container opened, at the moment it
-- journals them. A window the game hid part of is not counted, nor one some of whose slots were
-- already taken (another player's: what it held is known in part), nor a container opened while a
-- merchant, mail, trade, bank or auction window was open (busy: what it gave is unknown). A window
-- with a slot of several sources whose quantities disagreed with the slot's (odd) is counted: each
-- source's own quantity is what it is credited with. Needs Core and Harvest; a creature's name is
-- the itemSource capability's (the Compendium's, when it is loaded).
--
-- What it keeps (a tally is { n windows, c copper, i = items }):
--   mobs[npcID]  = tally of corpses opened, plus { k kills, e corpses
--                  confirmed empty (alone only: in a group it may be another's),
--                  t tagged by someone else,
--                  g = { [kind] = tally }, m = { [uiMapID] = kills },
--                  z = { [uiMapID] = { [kind] = tally } },
--                  p = spots of its kills, l = time of the last kill }
--                  kinds: loot, skin, herb, mine, pick
--                  w = { [item name] = corpses opened or found empty while a
--                  quest in the log still needed that item },
--                  q = { [item name] = items + id }: a quest item while one
--                  needed it, kept out of the corpse tally (without one, an
--                  ordinary drop)
--                  a skin, herb or mine tally also keeps r = { [rank] = tally },
--                  by the Bountiful Harvest rank in effect (0 when not taken);
--                  what its n has beyond them was gathered with the rank unread
--   party[npcID] = the same, for kills and corpses in a group (Harvest's group size above 0 at
--                  the kill and at the window): what a group's corpse holds for us is not
--                  what a lone one's does, so they are never pooled (the Fable audit's 8)
--   nodes[objectID] = tally + kind, p spots  herb, mine (with r), chests
--   containers[itemID] = tally               opened from the bags: from its
--                                            window, or for one that pays
--                                            with none (Forever's Coin Pouches)
--                                            as Harvest tells it; mixed: openings
--                                            whose items could not be told apart
--   fish[uiMapID][objectID] = tally          by what was fished: the bobber
--                                            or a school (0: neither named,
--                                            and a catch that came up empty),
--                                            with p spots
--   fishAreas[uiMapID][areaID] = tally       the catches by each area the game
--                                            names where the line was cast
--   an empty window (Harvest's empty line: a cast that opened nothing) is a
--   window that gave nothing of what the cast was aimed at (on.empty)
--   spots: { [uiMapID] = { [x * 100 + y] = times } }, where the player stood,
--          on a 1% grid of the map
--   session = tally + { at start time, k kills, g = { [run] = tally } }: since the
--          last login. Creature runs separate kill, skin, pick, mine and herb,
--          prefixed with party: for grouped records. Objects, fish and containers have their own runs.
--   items: [itemID] = { n windows it was in, q total, h = { [stack] = times } }
--   log: every kill, "time npcID uiMapID"
--   grouped: [Harvest's number of a kill] = time: a kill in a group, for its corpse's line
--   found: [Harvest's number of a kill] = { t, item names }: the corpses found
--          empty and what w counted for each, for as long as Harvest may still
--          say one was lootable after all

WC.Saved("WowCompanion_Loot", "WowCompanionLootDB")

local L = {}
WC.Loot = L
local listeners = {}
function L.OnChanged(fn) listeners[#listeners + 1] = fn end
local function changed()
	for i = 1, #listeners do listeners[i]() end
end

-- a creature's name (the record keeps none of its own): the game's, else other players' record of
-- it, through the itemSource capability (the Compendium's, when it is loaded); nil without one
function L.NpcName(id)
	local src = WC.Has and WC.Has("itemSource", "npcName") and WC.Use("itemSource")
	return src and src.npcName(id) or nil
end

L.RUNS = { "kill", "skin", "herb", "mine", "pick", "party:kill", "party:skin", "party:herb",
	"party:mine", "party:pick", "gather", "fish", "open" }

local function db()
	local d = WowCompanionLootDB
	d.mobs = d.mobs or {}
	d.nodes = d.nodes or {}
	d.fish = d.fish or {}
	d.containers = d.containers or {}
	d.log = d.log or {}
	d.found = d.found or {}
	d.party = d.party or {}
	d.grouped = d.grouped or {}
	d.session = d.session or { at = time(), k = 0, n = 0, c = 0, i = {}, g = {} }
	d.session.g = d.session.g or {}
	return d
end

-- one more time at the record's spot, when the game gave a position there
local function spot(tally, rec)
	if not rec.map or not rec.x then return end
	local cell = math.min(99, math.floor(rec.x / 10)) * 100 + math.min(99, math.floor(rec.y / 10))
	tally.p = tally.p or {}
	tally.p[rec.map] = tally.p[rec.map] or {}
	tally.p[rec.map][cell] = (tally.p[rec.map][cell] or 0) + 1
end

-- a creature's tally, alone or in a group
local function mob(id, group)
	local d = db()
	local of = group and group > 0 and d.party or d.mobs
	local m = of[id]
	if not m then
		m = { k = 0, n = 0, e = 0, t = 0, c = 0, i = {}, g = {}, m = {}, z = {} }
		of[id] = m
	end
	return m
end

local function addItems(into, items)
	for id, q in pairs(items) do
		local r = into[id]
		if not r then r = { n = 0, q = 0, h = {} } into[id] = r end
		r.n = r.n + 1
		r.q = r.q + q
		r.h[q] = (r.h[q] or 0) + 1
	end
end

local function tally(rec, e)
	rec.n = (rec.n or 0) + 1
	rec.c = (rec.c or 0) + e.copper
	addItems(rec.i, e.items)
end

-- items an unfinished objective of a quest in the log asks for, by name ("2/4
-- Name" or "Name: 2/4"): the game names them only in the objective's text
local function wanted()
	local needed = {}
	for i = 1, C_QuestLog.GetNumQuestLogEntries() or 0 do
		local q = C_QuestLog.GetInfo(i)
		if q and not q.isHeader and q.questID then
			for _, o in ipairs(C_QuestLog.GetQuestObjectives(q.questID) or {}) do
				local name, counted = WC.ObjectiveName(o.type == "item" and not o.finished and o.text)
				if counted then needed[name] = true end
			end
		end
	end
	return needed
end

-- one more corpse of m seen while each needed item could drop; the names counted
local function chance(m, need)
	local names = {}
	m.w = m.w or {}
	for name in pairs(need) do
		m.w[name] = (m.w[name] or 0) + 1
		names[#names + 1] = name
	end
	return names
end

-- a quest item a quest needs now leaves the corpse's tally for m.q
local function questDrops(m, e, need)
	local rest = {}
	for id, q in pairs(e.items) do
		local name = C_Item.GetItemInfo(id)
		local class = select(6, C_Item.GetItemInfoInstant(id))
		if class == Enum.ItemClass.Questitem and name and need[name] then
			m.q = m.q or {}
			local r = m.q[name]
			if not r then r = { id = id, n = 0, q = 0, h = {} } m.q[name] = r end
			r.n, r.q = r.n + 1, r.q + q
			r.h[q] = (r.h[q] or 0) + 1
		else
			rest[id] = q
		end
	end
	e.items = rest
end

local function sub(parent, key)
	local rec = parent[key]
	if not rec then rec = { n = 0, c = 0, i = {} } parent[key] = rec end
	return rec
end

-- a gathering's tally, and its share under the rank in effect
local function gathered(rec, e, rank)
	tally(rec, e)
	if rank then
		rec.r = rec.r or {}
		tally(sub(rec.r, rank), e)
	end
end

-- a creature's kinds of tally, by Harvest's kind of window
local CORPSE = { kill = "loot", skin = "skin", herb = "herb", mine = "mine", pick = "pick" }

local on = {}

-- a login begins a session; the corpses Harvest can no longer speak of are let go
function on.session(rec)
	local d = db()
	if rec.start == "login" then d.session = { at = time(), k = 0, n = 0, c = 0, i = {}, g = {} } end
	for k, found in pairs(d.found) do
		if time() - found.t >= Harvest.Model.KEEP then d.found[k] = nil end
	end
	for k, t in pairs(d.grouped) do
		if time() - t >= Harvest.Model.KEEP then d.grouped[k] = nil end
	end
end

function on.kill(rec)
	local d, m, map = db(), mob(rec.npc, rec.group), rec.map or 0
	if rec.group and rec.group > 0 then d.grouped[rec.k] = time() end
	m.k = m.k + 1
	m.l = time()
	m.m[map] = (m.m[map] or 0) + 1
	spot(m, rec)
	d.session.k = d.session.k + 1
	d.log[#d.log + 1] = time() .. " " .. rec.npc .. " " .. map
end

-- a corpse of ours that gave nothing is empty or another player's; one Harvest
-- called so and then saw opened was neither
function on.corpse(rec)
	local d = db()
	local m = mob(rec.npc, d.grouped[rec.k] and 1 or 0)
	if rec.was == "empty" then
		m.e = m.e - 1
		for _, name in ipairs(d.found[rec.k] or {}) do m.w[name] = m.w[name] - 1 end
		d.found[rec.k] = nil
	elseif rec.was == "tagged" then
		m.t = (m.t or 0) - 1
	end
	if rec.result == "empty" then
		m.e = m.e + 1
		local found = chance(m, wanted())
		found.t = time()
		d.found[rec.k] = found
	elseif rec.result == "tagged" then
		m.t = (m.t or 0) + 1
	end
end

function on.loot(rec)
	-- (a window naming no source is no thing's: a catch's alone is its map's, unnamed)
	if rec.hid or rec.taken or (rec.id == nil and rec.window ~= "fish") then return end
	local d, map = db(), rec.map or 0
	local e = { items = rec.items, copper = rec.copper }
	local run
	if rec.window == "fish" then
		run = "fish"
		d.fish[map] = d.fish[map] or {}
		local source = sub(d.fish[map], rec.src == "object" and rec.id or 0)
		tally(source, e)
		spot(source, rec)
		-- live, the areas a table of IDs; read back, Harvest's "id,id" text
		local areas = type(rec.area) == "table" and rec.area or {}
		if type(rec.area) == "string" then for a in rec.area:gmatch("%d+") do areas[#areas + 1] = tonumber(a) end end
		for _, a in ipairs(areas) do
			d.fishAreas = d.fishAreas or {}
			d.fishAreas[map] = d.fishAreas[map] or {}
			tally(sub(d.fishAreas[map], a), e)
		end
	elseif rec.src == "npc" then
		local kind = CORPSE[rec.window]
		if not kind then return end
		run = kind == "loot" and "kill" or kind
		if rec.group and rec.group > 0 then run = "party:" .. run end
		local m = mob(rec.id, rec.group)
		if kind == "loot" then
			local need = wanted()
			questDrops(m, e, need)
			chance(m, need)
		end
		m.z = m.z or {}
		m.z[map] = m.z[map] or {}
		gathered(sub(m.z[map], kind), e, rec.rank)
		if kind == "loot" then tally(m, e) else gathered(sub(m.g, kind), e, rec.rank) end
	elseif rec.src == "object" then
		run = "gather"
		local o = d.nodes[rec.id]
		if not o then
			o = { n = 0, c = 0, i = {}, kind = rec.window == "open" and "object" or rec.window }
			d.nodes[rec.id] = o
		end
		gathered(o, e, rec.rank)
		spot(o, rec)
	elseif rec.window == "item" then
		run = "open"
		tally(sub(d.containers, rec.id), e)
	else
		return
	end
	tally(d.session, e)
	tally(sub(d.session.g, run), e)
end

-- An empty window (Harvest's empty line) is a window of what the cast was aimed at that gave
-- nothing, counted as on.loot counts one: the node's or the creature's with its rank, a catch on its
-- bobber (or its map's 0); one that names nothing (before schema 26, or no target) only in the
-- session's run where the cast says it (skinning and picking a pocket a creature's, opening an
-- object's), a herb's or ore's none (a node's or a creature's, CORPSE: it does not say which)
local EMPTY_RUN = { skin = "skin", pick = "pick", open = "gather" }
function on.empty(rec)
	if rec.window == "fish" or (rec.src and rec.id) then
		return on.loot({ window = rec.window, src = rec.src, id = rec.id, group = rec.group, map = rec.map, x = rec.x, y = rec.y, rank = rec.rank,
			items = {}, copper = 0 })
	end
	local run = EMPTY_RUN[rec.window or ""]
	if not run then return end
	local d, e = db(), { items = {}, copper = 0 }
	tally(d.session, e)
	tally(sub(d.session.g, run), e)
end

function on.container(rec)
	if rec.busy then return end
	local d = db()
	local opened = sub(d.containers, rec.id)
	rec = { copper = rec.copper, items = rec.items or {}, mixed = rec.mixed } -- mixed: its items unknown
	tally(opened, rec)
	if rec.mixed then opened.mixed = (opened.mixed or 0) + 1 end
	tally(d.session, rec)
	tally(sub(d.session.g, "open"), rec)
end

Harvest.On("Loot", function(rec)
	local handle = on[rec.kind]
	if not handle then return end
	handle(rec)
	changed()
end)

function L.Mob(id, group)
	local of = WowCompanionLootDB and WowCompanionLootDB[group and "party" or "mobs"]
	local m = of and of[id]
	if m and m.n + m.e > 0 then return m end
end

-- a creature's corpses as the record holds them, nothing priced: { times, items }; nil with none
function L.Corpses(id)
	local m = L.Mob(id)
	if not m then return nil end
	return { times = m.n + m.e, items = m.i or {} }
end

function L.Container(id)
	local rec = WowCompanionLootDB and WowCompanionLootDB.containers and WowCompanionLootDB.containers[id]
	if rec and rec.n > 0 then return rec end
end

-- an object's tally (a node, a chest), nil with none: { kind, n openings, c, i }
function L.Node(id)
	local o = WowCompanionLootDB and WowCompanionLootDB.nodes and WowCompanionLootDB.nodes[id]
	if o and (o.n or 0) > 0 then return o end
end

-- the catches on one map by each area the game named where the line was cast: { [areaID] = n }
function L.FishAreas(map)
	local out = {}
	for area, t in pairs(WowCompanionLootDB and WowCompanionLootDB.fishAreas and WowCompanionLootDB.fishAreas[map] or {}) do out[area] = t.n end
	return out
end

-- Stream unpriced counts so a catalogue can read item IDs without building every sample.
local function emitSample(out, visit, pace, id, r, kind, side, src, of, denominator, group, map, rank, needed)
	local row = { item = id, type = kind, [side] = src, of = of, denominator = denominator,
		group = group, map = map, harvest = rank, needed = needed, drops = r.n, quantity = r.q, source = "Harvest" }
	if out then
		out[#out + 1] = row
	else
		visit(row)
		if pace then pace() end
	end
end
local function sampleItems(out, visit, pace, item, t, kind, side, src, of, denominator, group, map, rank, needed)
	if not t then return end
	if item then
		if t[item] then emitSample(out, visit, pace, item, t[item], kind, side, src, of, denominator, group, map, rank, needed) end
	else
		for id, r in pairs(t) do
			emitSample(out, visit, pace, id, r, kind, side, src, of, denominator, group, map, rank, needed)
		end
	end
end
local function sampleWindow(out, visit, pace, item, t, kind, side, src, map, group)
	sampleItems(out, visit, pace, item, t.i, kind, side, src, t.n, "windows", group, map)
	for rank, v in pairs(t.r or {}) do
		sampleItems(out, visit, pace, item, v.i, kind, side, src, v.n, "windows", group, map, rank)
	end
end
local function sampleMob(out, visit, pace, item, id, m, group)
	if not m then return end
	sampleItems(out, visit, pace, item, m.i, "drop", "npc", id, m.n + m.e, "resolved corpses", group)
	for name, r in pairs(m.q or {}) do
		if r.id and (not item or r.id == item) then
			emitSample(out, visit, pace, r.id, r, "drop", "npc", id, m.w[name], "eligible corpses", group, nil, nil, name)
		end
	end
	for kind, t in pairs(m.g or {}) do sampleWindow(out, visit, pace, item, t, kind, "npc", id, nil, group) end
	for map, kinds in pairs(m.z or {}) do
		for kind, t in pairs(kinds) do sampleWindow(out, visit, pace, item, t, kind == "loot" and "drop" or kind, "npc", id, map, group) end
	end
end
local function eachSample(item, npc, visit, pace, out)
	local d = WowCompanionLootDB or {}
	local mobs = d.mobs
	if mobs then
		if npc then sampleMob(out, visit, pace, item, npc, mobs[npc], false)
		else for id, m in pairs(mobs) do sampleMob(out, visit, pace, item, id, m, false) end end
	end
	local party = d.party
	if party then
		if npc then sampleMob(out, visit, pace, item, npc, party[npc], true)
		else for id, m in pairs(party) do sampleMob(out, visit, pace, item, id, m, true) end end
	end
	if npc then return out end
	for id, t in pairs(d.nodes or {}) do sampleWindow(out, visit, pace, item, t, t.kind == "object" and "open" or t.kind, "object", id) end
	for id, t in pairs(d.containers or {}) do sampleWindow(out, visit, pace, item, t, "inside", "container", id) end
	for map, objects in pairs(d.fish or {}) do
		for id, t in pairs(objects) do sampleWindow(out, visit, pace, item, t, "fish", "object", id, map) end
	end
	return out
end

function L.EachSample(item, npc, visit, pace)
	eachSample(item, npc, visit, pace)
end

function L.Samples(item, npc)
	return eachSample(item, npc, nil, nil, {})
end

local function merge(into, t)
	into.n, into.c = into.n + (t.n or 0), into.c + (t.c or 0)
	for id, r in pairs(t.i or {}) do
		local to = into.i[id]
		if not to then to = { n = 0, q = 0 } into.i[id] = to end
		to.n, to.q = to.n + r.n, to.q + r.q
	end
end
local function run(key) return { key = key, n = 0, c = 0, i = {} } end

function L.Haul(scope)
	local d = WowCompanionLootDB or {}
	local out = { runs = {}, k = 0 }
	local by = {}
	for _, key in ipairs(L.RUNS) do by[key] = run(key) out.runs[#out.runs + 1] = by[key] end
	if scope == "session" then
		local s = d.session or {}
		out.at, out.k = s.at, s.k or 0
		for key, t in pairs(s.g or {}) do if by[key] then merge(by[key], t) end end
		return out
	end
	for i, of in ipairs({ d.mobs or {}, d.party or {} }) do
		local prefix = i == 1 and "" or "party:"
		for _, m in pairs(of) do
			out.k = out.k + (m.k or 0)
			merge(by[prefix .. "kill"], m)
			for kind, g in pairs(m.g or {}) do merge(by[prefix .. kind], g) end
		end
	end
	for _, o in pairs(d.nodes or {}) do merge(by.gather, o) end
	for _, sources in pairs(d.fish or {}) do
		for _, t in pairs(sources) do merge(by.fish, t) end
	end
	for _, t in pairs(d.containers or {}) do merge(by.open, t) end
	return out
end

function L.HaulHere(map)
	local d = WowCompanionLootDB or {}
	local out = run("here")
	for _, of in ipairs({ d.mobs or {}, d.party or {} }) do
		for _, m in pairs(of) do
			for _, t in pairs(m.z and m.z[map] or {}) do merge(out, t) end
		end
	end
	for _, t in pairs(d.fish and d.fish[map] or {}) do merge(out, t) end
	return out
end

-- The record as text, under one line naming the tool that ranks farms from it (an
-- agent reading this to rank farms is going around that tool), then one line per
-- creature, node, container or fishing source, most kills first:
--   npc 4397 Mudrock Spikeshell | kills 40 opened 36 empty 2 tagged 1
--     copper 5120 | maps 1413x40 | 5503:9 q9 (1x9) ... | skin 30 copper 0: ...
-- An item "id:n qQ (stack x times)" was in n windows, Q in all; a gathering's
-- [Bountiful Harvest n: ...] is its share at that rank. npcID limits
-- it to one creature and adds its record per zone.
function WowCompanion_LootText(npcID)
	local d = db()
	local function items(t)
		local out = {}
		for id, r in pairs(t) do
			local h = {}
			for q, times in pairs(r.h) do h[#h + 1] = q .. "x" .. times end
			table.sort(h)
			out[#out + 1] = ("%d:%d q%d (%s)"):format(id, r.n, r.q, table.concat(h, ","))
		end
		table.sort(out)
		return table.concat(out, " ")
	end
	local function record(r)
		local text = ("%d copper %d: %s"):format(r.n, r.c or 0, items(r.i))
		for rank, t in pairs(r.r or {}) do
			text = text .. (" [Bountiful Harvest %d: %d copper %d: %s]"):format(rank, t.n, t.c or 0, items(t.i))
		end
		return text
	end
	local ids = {}
	for _, of in ipairs({ d.mobs, d.party }) do
		for id in pairs(of) do
			if not npcID or id == npcID then ids[#ids + 1] = { id = id, m = of[id], group = of == d.party } end
		end
	end
	table.sort(ids, function(x, y) return x.m.k > y.m.k end)
	local lines = { "-- where to farm, estimated per resolved solo kill at home auction prices: python -I tools/guard.py tools/farm.py <level> (farm.py mob <name>: one creature)" }
	for _, e in ipairs(ids) do
		local id, m = e.id, e.m
		local maps = {}
		for map, k in pairs(m.m) do maps[#maps + 1] = map .. "x" .. k end
		local line = ("npc %d %s%s | kills %d opened %d empty %d tagged %d copper %d | maps %s | %s"):format(
			id, L.NpcName(id) or "?", e.group and " (in a group)" or "", m.k, m.n, m.e, m.t or 0, m.c,
			table.concat(maps, ","), items(m.i))
		for kind, g in pairs(m.g) do line = line .. (" | %s %s"):format(kind, record(g)) end
		for name, of in pairs(m.w or {}) do
			local r = m.q and m.q[name]
			line = line .. (" | quest %s: %d of %d needed corpses"):format(r and (r.id .. " q" .. r.q) or name, r and r.n or 0, of)
		end
		lines[#lines + 1] = line
		if npcID then
			for map, kinds in pairs(m.z or {}) do
				for kind, r in pairs(kinds) do
					lines[#lines + 1] = ("  map %d %s %s"):format(map, kind, record(r))
				end
			end
		end
	end
	if not npcID then
		for id, o in pairs(d.nodes) do
			lines[#lines + 1] = ("object %d %s | %s"):format(id, o.kind, record(o))
		end
		for id, r in pairs(d.containers) do
			lines[#lines + 1] = ("container %d | %s"):format(id, record(r))
		end
		for map, sources in pairs(d.fish) do
			for id, r in pairs(sources) do
				lines[#lines + 1] = ("fish map %d object %d | %s"):format(map, id, record(r))
			end
		end
	end
	return table.concat(lines, "\n")
end
