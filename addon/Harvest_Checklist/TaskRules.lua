-- A cell's tasks, with no game calls (property-tested: python -I tools/test_checklist.py): the
-- facts still missing about what stands in a cell (docs/research/data-harvest/plan.md 6.1).
-- What is there comes from a database of spawns when one is installed (Sources.lua: where
-- creatures and objects stand, their roles and quests) and from what Harvest saw; what is
-- known comes from Harvest's records alone, folded in one at a time (T.Add). With no
-- database the tasks are those of what Harvest saw. A task blocks the cell's completion unless
-- one sitting could not be sure to finish it (T2): a creature's drops (Sample), a creature no
-- one knows has a window, and a gathering node (it needs its profession, and spawns among
-- spots). The ground's own task, every creature's nameplate seen, is
-- Checklist.lua's (G.Visit) and joins these in Tasks.lua.
local T = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.TaskRules = T

-- T1: the resolved corpses a creature's Sample aims at (plan.md; the player's number to set)
T.TRIALS = 100
-- the reaction (UnitReaction) from which a creature is friendly to the player
local FRIENDLY = 5
-- Harvest's gathering windows (Windows.lua: the cast that opened it) by skill line
local GATHER = { herb = 182, mine = 186 }
local PROFESSION = { [182] = "Herbalism", [186] = "Mining", [356] = "Fishing" }

-- What Harvest's records say, everything the rules read: places are a map's cells, by the
-- player's own place in the record (a creature's own place only from a vignette).
function T.Facts()
	return {
		at = {},       -- npc -> map -> { [cell] = true }: where its window opened (the player beside it) or its vignette stood
		seen = {},     -- npc -> map -> { [cell] = true }: where the player stood when sighting it
		killed = {},   -- npc -> map -> { [cell] = true }: where the player stood at a kill of it
		objects = {},  -- object -> map -> { [cell] = true }: opened from there (loot, gossip or quest window), or its vignette stood there
		gathered = {}, -- object -> skill line: opened by a gathering cast (a loot window "herb" or "mine")
		friendly = {}, -- npc -> true: sighted friendly to the player
		opened = {},   -- npc -> true: a window of it opened (gossip, merchant, trainer, quest) or a quest handed in to it
		quest = {},    -- npc -> true: a quest window of it opened, a quest handed in to it, or a window of it listed quests
		offers = {},   -- npc -> true: a window listing its quests (gossip or greeting) was recorded with none hidden
		vendor = {},   -- npc -> "whole" (a list read with nothing left out) or "part"
		trainer = {},  -- npc -> "whole" (nothing left out, available and unavailable shown) or "part"
		kills = {},    -- k -> { npc, solo }
		result = {},   -- k -> its corpse's result, the last said
	}
end

local function mark(t, id, map, cell)
	if not (id and map and cell) then return false end
	local maps = t[id] or {}
	t[id] = maps
	local cells = maps[map] or {}
	maps[map] = cells
	if cells[cell] then return false end
	cells[cell] = true
	return true
end

local function set(t, id, v)
	if t[id] == v then return false end
	t[id] = v
	return true
end

local function list(f, kind, rec, whole)
	local was = f[kind][rec.npc]
	local now = (whole or was == "whole") and "whole" or "part"
	return set(f[kind], rec.npc, now)
end

-- Fold one of Harvest's records (Model.lua's shape, as Harvest.On hands it over or
-- Records.lua reads it back) into facts f; cellOf(map, x, y) is the cell holding a point (nil
-- off a gridded map). True when anything the rules read changed.
function T.Add(f, rec, cellOf)
	local kind = rec.kind
	local function cell(x, y) return rec.map and x and cellOf(rec.map, x, y) end
	if kind == "unit" then
		local a = mark(f.seen, rec.npc, rec.map, cell(rec.x, rec.y))
		local b = (rec.reaction or 0) >= FRIENDLY and set(f.friendly, rec.npc, true)
		return a or b
	elseif kind == "dialog" then
		if rec.src == "object" then return mark(f.objects, rec.id, rec.map, cell(rec.x, rec.y)) end
		if rec.src ~= "npc" then return false end
		local a = mark(f.at, rec.id, rec.map, cell(rec.x, rec.y))
		local b = set(f.opened, rec.id, true)
		local c = rec.what == "quest" and set(f.quest, rec.id, true)
		return a or b or c or false
	elseif kind == "vendor" or kind == "trainer" then
		local a = mark(f.at, rec.npc, rec.map, cell(rec.x, rec.y))
		local b = set(f.opened, rec.npc, true)
		local c
		if kind == "vendor" then
			c = list(f, "vendor", rec, rec.hid == nil)
		else
			c = list(f, "trainer", rec, rec.hid == nil and rec.filtered == false)
		end
		return a or b or c
	elseif kind == "offer" then
		if rec.src ~= "npc" then return false end
		local a = set(f.opened, rec.id, true)
		local b = #(rec.rows or {}) > 0 and set(f.quest, rec.id, true)
		local c = rec.window ~= "detail" and rec.hid == nil and set(f.offers, rec.id, true)
		return a or b or c or false
	elseif kind == "handin" then
		if rec.src ~= "npc" then return false end
		local a = set(f.opened, rec.id, true)
		return set(f.quest, rec.id, true) or a
	elseif kind == "loot" then
		if rec.src ~= "object" then return false end
		local a = mark(f.objects, rec.id, rec.map, cell(rec.x, rec.y))
		local line = GATHER[rec.window]
		return line and set(f.gathered, rec.id, line) or a
	elseif kind == "vignette" then
		local into = rec.src == "object" and f.objects or rec.src == "npc" and f.at
		return into and mark(into, rec.id, rec.map, cell(rec.x, rec.y)) or false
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

-- the order a cell's tasks are listed in: by kind, then by ID
T.ORDER = { walk = 1, visit = 2, object = 3, sample = 4 }
local ROLE = { vendor = 1, trainer = 2, quest = 3, unknown = 4 }
local function before(a, b)
	if a.kind ~= b.kind then return T.ORDER[a.kind] < T.ORDER[b.kind] end
	if a.role ~= b.role then return (ROLE[a.role] or 0) < (ROLE[b.role] or 0) end
	return (a.npc or a.object) < (b.npc or b.object)
end
T.Before = before

local function cellsOf(t, id, map)
	return t[id] and t[id][map]
end

-- Every task of map's cells but the ground's: { [cell] = { task, ... } }, each list in T.ORDER.
-- spawns: the database's on this map, { kind = "npc" | "object", id, cell } each (empty
-- without one); known: its facts by ID, { npc = fn(id), object = fn(id) } (Sources.lua), nil
-- for an ID it lacks or without one:
--   npc(id) = { vendor, trainer, class (a class trainer's), quest (gives or takes one),
--                service (any other role), faction (its side: "A", "H", "AH" for both; nil for neither), after (the
--                quest after which it sells) }
--   object(id) = { treasure, loot, quest (starts, takes or is an objective of one), mailbox,
--                  gather (a gathering node's skill line: 182 Herbalism, 186 Mining, 356 Fishing) }
-- who: the character (T4): { faction = "A" | "H", class = "DRUID", done = fn(quest) }.
-- A task: { kind, role (a visit's), npc | object, done, blocks, source ("database": it is
-- here because the database places it; "harvest": because Harvest saw it here), placed ("spawn",
-- "opened": a window of it opened here, "seen": sighted or killed from here), why, finish,
-- have and want (a Sample's), gather (an object's, when it is a gathering node: its skill line,
-- from the database or a gathering window of Harvest's) }.
function T.Map(f, map, spawns, known, who)
	local out = {}
	local none = function() return nil end
	local npcOf = known and known.npc or none
	local objectOf = known and known.object or none
	local resolved = T.Resolved(f)
	local function add(cell, task)
		local l = out[cell] or {}
		out[cell] = l
		l[#l + 1] = task
	end

	local function npc(cell, id, source, placed)
		local info = npcOf(id)
		if info and info.faction and not (who.faction and info.faction:find(who.faction, 1, true)) then return end -- not this side's (T4)
		local base = { npc = id, source = source, placed = placed }
		local function task(t)
			for k, v in pairs(base) do t[k] = v end
			add(cell, t)
		end
		local vendor = (info and info.vendor) or f.vendor[id]
		local trainer = (info and info.trainer) or f.trainer[id]
		local quest = (info and info.quest) or f.quest[id]
		local locked = info and info.after and not f.vendor[id] and not who.done(info.after)
		if vendor and not locked then
			local state = f.vendor[id]
			task({ kind = "visit", role = "vendor", done = state == "whole", blocks = true,
				why = state == "part" and "what it sells was read only with rows the game hid"
					or (f.vendor[id] and "a vendor" or "listed as a vendor") .. "; what it sells is not recorded",
				finish = "open its merchant window with every row read" })
		end
		if trainer and not (info and info.class and info.class ~= who.class) then
			local state = f.trainer[id]
			task({ kind = "visit", role = "trainer", done = state == "whole", blocks = true,
				why = state == "part" and "what it teaches was read only with a filter off or rows the game hid"
					or "listed as a trainer; what it teaches is not recorded",
				finish = "open its trainer window with the available and unavailable services shown" })
		end
		if quest then
			task({ kind = "visit", role = "quest", done = f.offers[id] == true, blocks = true,
				why = f.offers[id] and "the quests it offers are recorded"
					or "listed as giving or taking quests; the quests it offers are not recorded",
				finish = "open its window showing its list of quests (gossip or greeting), every quest's ID read" })
		end
		if not (vendor or trainer or quest) and not info and f.friendly[id] and not f.opened[id] then
			task({ kind = "visit", role = "unknown", done = false, blocks = false,
				why = "friendly and in no database: whether it has a window at all is unknown",
				finish = "speak to it" })
		end
		local fights = info and not (vendor or trainer or quest or info.service or info.faction or f.friendly[id])
		if fights or (cellsOf(f.killed, id, map) or {})[cell] then
			local have = resolved[id] or 0
			task({ kind = "sample", done = have >= T.TRIALS, blocks = false, have = have, want = T.TRIALS,
				why = "its drops are known from " .. have .. " resolved corpses",
				finish = "kill it alone and loot it: " .. T.TRIALS .. " resolved corpses (T1)" })
		end
	end

	-- creatures: where the database places them on this map, else where Harvest opened them,
	-- else where Harvest saw or killed them from
	local placed, objectsHere = {}, {}
	for _, s in ipairs(spawns) do
		if s.kind == "npc" then
			placed[s.id] = placed[s.id] or {}
			placed[s.id][s.cell] = true
		else
			objectsHere[s.cell] = objectsHere[s.cell] or {}
			objectsHere[s.cell][s.id] = true
		end
	end
	for id, cells in pairs(placed) do
		for cell in pairs(cells) do npc(cell, id, "database", "spawn") end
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

	-- objects: the database's that a window of Harvest's can confirm (treasure, loot, quest, a
	-- gathering node), and every one Harvest opened here; a gathering node never blocks
	local function confirmable(info)
		return info and (info.treasure or info.loot or info.quest or info.gather)
	end
	local function node(id, info)
		local line = (info and info.gather) or f.gathered[id]
		return line, line and ("a gathering node (" .. (PROFESSION[line] or "skill line " .. line) .. "): it needs the profession and spawns among spots, so it never blocks; ") or ""
	end
	for cell, ids in pairs(objectsHere) do
		for id in pairs(ids) do
			local info = objectOf(id)
			if confirmable(info) then
				local line, said = node(id, info)
				add(cell, { kind = "object", object = id, source = "database", placed = "spawn", blocks = not line,
					gather = line, done = (cellsOf(f.objects, id, map) or {})[cell] == true,
					why = said .. "the database places it here",
					finish = "open one from this cell (a loot, gossip or quest window), or see its vignette here" })
			end
		end
	end
	for id, maps in pairs(f.objects) do
		for cell in pairs(maps[map] or {}) do
			local info = objectsHere[cell] and objectsHere[cell][id] and objectOf(id)
			if not confirmable(info) then
				local line, said = node(id, objectOf(id))
				add(cell, { kind = "object", object = id, source = "harvest", placed = "opened", blocks = not line,
					gather = line, done = true, why = said .. "opened from this cell", finish = "opened" })
			end
		end
	end

	for _, l in pairs(out) do table.sort(l, before) end
	return out
end

-- a list's blocking tasks: open, done
function T.Open(tasks)
	local open, done = 0, 0
	for _, t in ipairs(tasks or {}) do
		if t.blocks then
			if t.done then done = done + 1 else open = open + 1 end
		end
	end
	return open, done
end

return T
