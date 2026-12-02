-- The open questions about what stands in a cell, with no game calls (property-tested: python
-- -I tools/test_checklist.py; docs/research/data-harvest/plan.md 6.1). A question is a thing a
-- record of Harvest's could fill in; it stays open until one does, and once answered it stays
-- listed as a fact. Nothing is ranked or weighed, and a cell is never finished: a cell has
-- questions, open or answered, and nothing else. What may stand there comes from a database
-- of spawns when one is installed (Sources.lua: where creatures and objects stand, their roles
-- and quests) and from what Harvest saw; the answers come from Harvest's records alone, folded
-- in one at a time (T.Add). With no database the questions are those of what Harvest saw. The
-- ground's own questions (which creatures stand here, what stands on its other levels) are
-- Questions.lua's and join these there.
local T = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.QuestionRules = T

-- T1: the resolved corpses a creature's drops are known from (plan.md; the player's number to set)
T.TRIALS = 100
-- the reaction (UnitReaction) from which a creature is friendly to the player
local FRIENDLY = 5
-- Harvest's gathering windows (Windows.lua: the cast that opened it) by skill line
local GATHER = { herb = 182, mine = 186 }
local PROFESSION = { [182] = "Herbalism", [186] = "Mining", [356] = "Fishing" }

-- What Harvest's records say, everything the rules read: places are a map's cells, by the
-- player's own place in the record (a creature's own place only from a vignette); times are
-- the server's when the record was written.
function T.Facts()
	return {
		at = {},       -- npc -> map -> { [cell] = true }: where its window opened (the player beside it) or its vignette stood
		seen = {},     -- npc -> map -> { [cell] = true }: where the player stood when sighting it
		plates = {},   -- npc -> map -> { ["x y reach"] = { x, y, reach, time } }: where the player stood (thousandths)
		               -- when its nameplate showed, the plates reaching reach yards then; the first time each
		killed = {},   -- npc -> map -> { [cell] = true }: where the player stood at a kill of it
		objects = {},  -- object -> map -> { [cell] = time }: first opened from there (loot, gossip or quest window), or its vignette stood there
		gathered = {}, -- object -> skill line: opened by a gathering cast (a loot window "herb" or "mine")
		friendly = {}, -- npc -> true: sighted friendly to the player
		opened = {},   -- npc -> time: a window of it first opened (gossip, merchant, trainer, quest) or a quest handed in to it
		quest = {},    -- npc -> true: a quest window of it opened, a quest handed in to it, or a window of it listed quests
		offers = {},   -- npc -> { n, time }: the last window listing its quests (gossip or greeting) with none hidden, n quests
		vendor = {},   -- npc -> { whole, n, time }: the last list read with nothing left out (n rows), else { whole = false }
		trainer = {},  -- npc -> the same, whole when available and unavailable were shown and nothing hidden
		kills = {},    -- k -> { npc, solo }
		result = {},   -- k -> its corpse's result, the last said
	}
end

local function mark(t, id, map, cell, v)
	if not (id and map and cell) then return false end
	local maps = t[id] or {}
	t[id] = maps
	local cells = maps[map] or {}
	maps[map] = cells
	if cells[cell] then return false end
	cells[cell] = v or true
	return true
end

local function set(t, id, v)
	if t[id] == v then return false end
	t[id] = v
	return true
end

-- a list read: whole ones replace what was known, a part one only when nothing was
local function list(t, id, whole, n, time)
	local was = t[id]
	if whole then
		if was and was.whole and was.n == n and was.time == time then return false end
		t[id] = { whole = true, n = n, time = time }
		return true
	end
	if was then return false end
	t[id] = { whole = false }
	return true
end

-- Fold one of Harvest's records (Model.lua's shape, as Harvest.On hands it over or
-- Records.lua reads it back) into facts f: cellOf(map, x, y) is the cell holding a point (nil
-- off a gridded map), time the server's when it was written, reach the yards the nameplates
-- reached in its session (its header's nameplateMaxDistance). True when anything the rules
-- read changed.
function T.Add(f, rec, cellOf, time, reach)
	local kind = rec.kind
	local function cell(x, y) return rec.map and x and cellOf(rec.map, x, y) end
	if kind == "unit" then
		local a = mark(f.seen, rec.npc, rec.map, cell(rec.x, rec.y))
		local b = (rec.reaction or 0) >= FRIENDLY and set(f.friendly, rec.npc, true)
		local c = false
		if rec.via == "plate" and rec.map and rec.x and rec.y and reach and reach > 0 then
			c = mark(f.plates, rec.npc, rec.map, rec.x .. " " .. rec.y .. " " .. reach,
				{ x = rec.x, y = rec.y, reach = reach, time = time })
		end
		return a or b or c
	elseif kind == "dialog" then
		if rec.src == "object" then return mark(f.objects, rec.id, rec.map, cell(rec.x, rec.y), time) end
		if rec.src ~= "npc" then return false end
		local a = mark(f.at, rec.id, rec.map, cell(rec.x, rec.y))
		local b = not f.opened[rec.id] and set(f.opened, rec.id, time)
		local c = rec.what == "quest" and set(f.quest, rec.id, true)
		return a or b or c or false
	elseif kind == "vendor" or kind == "trainer" then
		local a = mark(f.at, rec.npc, rec.map, cell(rec.x, rec.y))
		local b = not f.opened[rec.npc] and set(f.opened, rec.npc, time)
		local whole = rec.hid == nil and (kind == "vendor" or rec.filtered == false)
		local c = list(f[kind], rec.npc, whole, #(rec.rows or {}), time)
		return a or b or c
	elseif kind == "offer" then
		if rec.src ~= "npc" then return false end
		local a = not f.opened[rec.id] and set(f.opened, rec.id, time)
		local b = #(rec.rows or {}) > 0 and set(f.quest, rec.id, true)
		local c = false
		if rec.window ~= "detail" and rec.hid == nil then
			local n, was = #(rec.rows or {}), f.offers[rec.id]
			if not (was and was.n == n and was.time == time) then
				f.offers[rec.id], c = { n = n, time = time }, true
			end
		end
		return a or b or c
	elseif kind == "handin" then
		if rec.src ~= "npc" then return false end
		local a = not f.opened[rec.id] and set(f.opened, rec.id, time)
		return set(f.quest, rec.id, true) or a
	elseif kind == "loot" then
		if rec.src ~= "object" then return false end
		local a = mark(f.objects, rec.id, rec.map, cell(rec.x, rec.y), time)
		local line = GATHER[rec.window]
		return line and set(f.gathered, rec.id, line) or a
	elseif kind == "vignette" then
		if rec.src == "object" then return mark(f.objects, rec.id, rec.map, cell(rec.x, rec.y), time) end
		return rec.src == "npc" and mark(f.at, rec.id, rec.map, cell(rec.x, rec.y)) or false
	elseif kind == "kill" then
		f.kills[rec.k] = { npc = rec.npc, solo = rec.group == 0 }
		mark(f.killed, rec.npc, rec.map, cell(rec.x, rec.y))
		return true
	elseif kind == "corpse" then
		return set(f.result, rec.k, rec.result)
	end
	return false
end

-- npc -> its solo kills whose corpse is resolved, lootable or empty (T1's trials: plan.md 3.2,
-- the loot denominator)
function T.Resolved(f)
	local out = {}
	for k, kill in pairs(f.kills) do
		local r = f.result[k]
		if kill.solo and (r == "lootable" or r == "empty") then out[kill.npc] = (out[kill.npc] or 0) + 1 end
	end
	return out
end

-- The order a cell's questions are listed in: open ones first, then by kind, then by ID
T.ORDER = { ground = 1, levels = 2, here = 3, sells = 4, teaches = 5, offers = 6, window = 7, object = 8, node = 9, drops = 10 }
function T.Before(a, b)
	if (a.open == true) ~= (b.open == true) then return a.open == true end
	if a.kind ~= b.kind then return T.ORDER[a.kind] < T.ORDER[b.kind] end
	local x, y = a.npc or a.object or 0, b.npc or b.object or 0
	if x ~= y then return x < y end
	return a.key < b.key
end

local function cellsOf(t, id, map)
	return t[id] and t[id][map]
end

-- Every question of map's cells but the ground's own: { [cell] = { question, ... } }, each
-- list in T.Before's order. m: the map's size in yards, { w, h }; spawns: the database's on
-- this map, { kind = "npc" | "object", id, cell, x, y (yards east and south of its top left) }
-- each (empty without one); known: its facts by ID, { npc = fn(id), object = fn(id) }
-- (Sources.lua), nil for an ID it lacks or without one:
--   npc(id) = { vendor, trainer, class (a class trainer's), quest (gives or takes one),
--                service (any other role), faction (its side: "A", "H", "AH" for both; nil for neither), after (the
--                quest after which it sells) }
--   object(id) = { treasure, loot, quest (starts, takes or is an objective of one), mailbox,
--                  gather (a gathering node's skill line: 182 Herbalism, 186 Mining, 356 Fishing) }
-- who: the character (T4: what it cannot open is not asked of it): { faction = "A" | "H",
-- class = "DRUID", flagged = fn(quest) (the quest completed) }.
-- A question: { kind (T.ORDER's), key (the same question in every cell it is listed in has the
-- same key), npc | object, source ("database": asked because the database places it here;
-- "harvest": because Harvest saw it here), placed ("spawn", "opened": a window of it opened
-- here, "seen": sighted or killed from here), ask (the question, in words), why (where it comes
-- from), open (true while no record answers it), how (open: the record that would), answer
-- and when (answered: what the record said, and the server's time it was written, when known),
-- have and want (drops: resolved corpses), gather (node: its skill line) }.
function T.Map(f, map, m, spawns, known, who)
	local out = {}
	local none = function() return nil end
	local npcOf = known and known.npc or none
	local objectOf = known and known.object or none
	local resolved = T.Resolved(f)
	-- a point of Harvest's is the player's place rounded to a thousandth: up to this far off
	local slack = math.sqrt(m.w * m.w + m.h * m.h) / 2000
	local function add(cell, q)
		local l = out[cell] or {}
		out[cell] = l
		l[#l + 1] = q
	end

	-- is it here: a nameplate of it showing from within the plates' reach of where the database
	-- places it (a creature's own place is never given: plan.md 7); the nearest such sighting
	local function here(id, cell, points)
		local q = { kind = "here", key = "here:" .. id .. ":" .. cell, ask = "does it stand here, as the database says",
			why = "the database places it in this cell", open = true,
			how = "its nameplate showing from within the nameplates' reach of where the database places it" }
		local best
		for _, p in pairs(cellsOf(f.plates, id, map) or {}) do
			local px, py = p.x * m.w / 1000, p.y * m.h / 1000
			for _, s in ipairs(points) do
				local d = math.sqrt((px - s.x) ^ 2 + (py - s.y) ^ 2)
				if d <= p.reach + slack and (not best or d < best.d or (d == best.d and p.time < best.time)) then
					best = { d = d, reach = p.reach, time = p.time }
				end
			end
		end
		if best then
			q.open, q.how = nil, nil
			q.answer = ("its nameplate showed %d yd from that place, nameplates reaching %d"):format(math.floor(best.d + 0.5), best.reach)
			q.when = best.time
		end
		return q
	end

	-- a list a window shows (vendor, trainer): open until one is read with nothing left out
	local function listed(q, state, words)
		if state and state.whole then
			q.answer, q.when = words:format(state.n), state.time
		else
			q.open = true
			if state then q.why = q.why .. "; read only with rows the game hid or a filter on" end
		end
		return q
	end

	local function npc(cell, id, source, placed, points)
		local info = npcOf(id)
		local function ask(q)
			q.npc, q.source, q.placed = id, source, placed
			add(cell, q)
		end
		if points then ask(here(id, cell, points)) end
		if info and info.faction and not (who.faction and info.faction:find(who.faction, 1, true)) then return end -- not this side's (T4)
		local vendor = (info and info.vendor) or f.vendor[id]
		local trainer = (info and info.trainer) or f.trainer[id]
		local quest = (info and info.quest) or f.quest[id]
		local locked = info and info.after and not f.vendor[id] and not who.flagged(info.after)
		if vendor and not locked then
			ask(listed({ kind = "sells", key = "sells:" .. id, ask = "what it sells",
				why = f.vendor[id] and "a vendor" or "listed as a vendor",
				how = "its merchant window open with every row read" }, f.vendor[id], "sells %d items"))
		end
		if trainer and not (info and info.class and info.class ~= who.class) then
			ask(listed({ kind = "teaches", key = "teaches:" .. id, ask = "what it teaches",
				why = f.trainer[id] and "a trainer" or "listed as a trainer",
				how = "its trainer window open with the available and unavailable services shown" }, f.trainer[id], "lists %d services"))
		end
		if quest then
			local o = f.offers[id]
			local q = { kind = "offers", key = "offers:" .. id, ask = "which quests it offers",
				why = f.quest[id] and "it gives or takes quests" or "listed as giving or taking quests" }
			if o then
				q.answer, q.when = ("listed %d quests"):format(o.n), o.time
			else
				q.open, q.how = true, "its window listing its quests (gossip or greeting), every quest's ID read"
			end
			ask(q)
		end
		if not (vendor or trainer or quest) and not info and f.friendly[id] then
			local q = { kind = "window", key = "window:" .. id, ask = "whether it has a window",
				why = "friendly and in no database" }
			if f.opened[id] then
				q.answer, q.when = "a window of it opened", f.opened[id]
			else
				q.open, q.how = true, "speaking to it"
			end
			ask(q)
		end
		local fights = not (vendor or trainer or quest or (info and (info.service or info.faction)) or f.friendly[id])
		if fights or (cellsOf(f.killed, id, map) or {})[cell] then
			local have = resolved[id] or 0
			local q = { kind = "drops", key = "drops:" .. id, ask = "what it drops", have = have, want = T.TRIALS,
				why = "drops are known from resolved corpses: a kill alone and its corpse looted or found empty (T1)" }
			if have >= T.TRIALS then
				q.answer = ("known from %d resolved corpses"):format(have)
			else
				q.open, q.how = true, ("%d more resolved corpses (%d of %d)"):format(T.TRIALS - have, have, T.TRIALS)
			end
			ask(q)
		end
	end

	-- creatures: where the database places them on this map, else where Harvest opened them,
	-- else where Harvest saw or killed them from
	local placed, objectsHere = {}, {}
	for _, s in ipairs(spawns) do
		if s.kind == "npc" then
			placed[s.id] = placed[s.id] or {}
			local points = placed[s.id][s.cell] or {}
			placed[s.id][s.cell] = points
			points[#points + 1] = s
		else
			objectsHere[s.cell] = objectsHere[s.cell] or {}
			objectsHere[s.cell][s.id] = true
		end
	end
	for id, cells in pairs(placed) do
		for cell, points in pairs(cells) do npc(cell, id, "database", "spawn", points) end
	end
	local harvested = {}
	for _, t in ipairs({ f.at, f.seen, f.killed }) do
		for id, maps in pairs(t) do
			if maps[map] and not placed[id] then harvested[id] = true end
		end
	end
	for id in pairs(harvested) do
		local at = cellsOf(f.at, id, map)
		if at then
			for cell in pairs(at) do npc(cell, id, "harvest", "opened") end
		else
			local from = {}
			for cell in pairs(cellsOf(f.seen, id, map) or {}) do from[cell] = true end
			for cell in pairs(cellsOf(f.killed, id, map) or {}) do from[cell] = true end
			for cell in pairs(from) do npc(cell, id, "harvest", "seen") end
		end
	end

	-- objects: the database's that a window of Harvest's can answer for (treasure, loot, quest,
	-- a gathering node), and every one Harvest opened here
	local function confirmable(info)
		return info and (info.treasure or info.loot or info.quest or info.gather)
	end
	local function object(cell, id, source, placed, info)
		local line = (info and info.gather) or f.gathered[id]
		local q = { object = id, source = source, placed = placed, gather = line }
		if line then
			q.kind, q.key = "node", "node:" .. id .. ":" .. cell
			q.ask = ("whether it spawns here (a gathering node, %s)"):format(PROFESSION[line] or "skill line " .. line)
		else
			q.kind, q.key, q.ask = "object", "object:" .. id .. ":" .. cell, "whether it stands here"
		end
		q.why = source == "database" and "the database places it in this cell" or "opened from this cell"
		local when = (cellsOf(f.objects, id, map) or {})[cell]
		if when then
			q.answer, q.when = "opened from this cell", when ~= true and when or nil
		else
			q.open, q.how = true, "one opened from this cell (a loot, gossip or quest window), or its vignette seen here"
		end
		add(cell, q)
	end
	for cell, ids in pairs(objectsHere) do
		for id in pairs(ids) do
			local info = objectOf(id)
			if confirmable(info) then object(cell, id, "database", "spawn", info) end
		end
	end
	for id, maps in pairs(f.objects) do
		for cell in pairs(maps[map] or {}) do
			local info = objectsHere[cell] and objectsHere[cell][id] and objectOf(id)
			if not confirmable(info) then object(cell, id, "harvest", "opened", objectOf(id)) end
		end
	end

	for _, l in pairs(out) do table.sort(l, T.Before) end
	return out
end

return T
