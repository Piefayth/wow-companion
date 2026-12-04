-- The open questions about what stands in a cell, with no game calls (property-tested: python
-- -I tools/test_checklist.py; player/research/data-harvest/plan.md 6.1). A question is a thing a
-- record of Harvest's could fill in; it stays open until one does, and once answered it stays
-- listed as a fact. Nothing is ranked or weighed, and a cell is never finished: a cell has
-- questions, open or answered, and nothing else. What stands there is only what Harvest saw
-- there: a database never puts a thing in a cell (its spawns are claims about a world that
-- changes by season, quest state and phase; the player, 2026-12-03), it only says more of a
-- thing seen (Sources.lua: its roles, the quests it gives and takes, their conditions, and the
-- one spawn point inside where a creature's records allow it to stand). A creature stands only
-- where its records prove: each bounds its distance from where the player stood (T.Add), and
-- its place is where every bound of one life holds (Grid.lua's G.Region); a creature is one ID,
-- its questions listed once in every cell one of its places overlaps (ctx.creature). The
-- answers come from Harvest's records alone, folded in one at a time (T.Add). A giver's
-- questions follow the character's quest state as Harvest recorded it (T.State, T.Possible:
-- docs/proposals/checklist-quest-states.md 5). The ground's own questions (which creatures
-- stand here, what stands on its other levels) are Questions.lua's and join these there.
local T = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.QuestionRules = T

-- T1: the resolved corpses a creature's drops are known from (plan.md; the player's number to set)
T.TRIALS = 100
-- The distances a record bounds, measured on Forever (player/research/plate-triangulation-results.md,
-- run 10, the truth a circle fitted to interaction distance 1's crossings; a bound too wide only
-- places less, one too narrow can call a creature that stood still one that moved):
-- CheckInteractDistance's indexes 1 to 4 (Harvest's `near` bits), { least, most } yards at which
-- each changes: 1 26.4 to 30.6 across creature kinds, 4 the same distance (28.9 on one); 2 and 3
-- read 9.5 on one creature, their spread across kinds unmeasured and taken as 1's (2.1 either way)
T.NEAR = { { 26.4, 30.6 }, { 7.4, 11.6 }, { 7.4, 11.6 }, { 26.4, 30.6 } }
-- a spell's range (Harvest's edge `range`, its rungs line's yards) changes this far past its
-- maximum: 0.6 to 1.8 yd on three spells (the creature's combat reach, most likely), widened by half
-- a yard each way for the kinds unmeasured
T.RANGE = { 0.1, 2.3 }
-- yards past the plates' reach (the header's nameplateMaxDistance) a creature with a plate may
-- stand: the target's plate shows further (run 3), by how much unmeasured
T.PLATE = 15
-- a window of a creature (gossip, merchant, quest, trainer) opens within interaction distance 2:
-- the edges round each window recorded so far had all four distances within (near 15)
T.WINDOW = T.NEAR[2][2]
-- a place no wider than this (its radius, yards) is a spot, a pin on the map: known at least as
-- exactly as a window opened by the creature places it (T.WINDOW), plus the rounding of the
-- record that bounds it most tightly (a place Harvest wrote in whole thousandths, before schema
-- 14, was rounded by up to half of one each way: a window recorded so is still a window's place).
-- A wider one is an area: where it may stand, not where it stands
T.SPOT = T.WINDOW
-- the reaction (UnitReaction) from which a creature is friendly to the player
local FRIENDLY = 5
-- Harvest's gathering windows (Windows.lua: the cast that opened it) by skill line
local GATHER = { herb = 182, mine = 186 }
local PROFESSION = { [182] = "Herbalism", [186] = "Mining", [356] = "Fishing" }

-- What Harvest's records say, everything the rules read: an object's places are a map's cells,
-- by the player's own place in the record; a creature's are bounds on its distance from the
-- player's places (thousandths of the map), { x, y, lo, hi }: it stood between lo and hi yards
-- from there; times are the server's when the record was written.
function T.Facts()
	return {
		lives = {},    -- life:map -> { npc, map, bounds = { bound, ... }, has = { [bound's text] = true }, first,
		               -- last }: one creature's life (Harvest's Edges.lua), the bounds its edges and windows
		               -- set on one map and the server's times of its first and last; life its GUID where a
		               -- life line named one, else scope:number (scope the UI session its numbers count in)
		guids = {},    -- scope:number -> the GUID Harvest's life line gave that life
		livesOf = {},  -- npc -> { life, ... }: the same lives, by creature
		sights = {},   -- npc -> map -> { bound, ... }: a sighting no life names, each a creature of its own
		               -- (a unit line, a vendor's or trainer's list, a window before schema 13; a vignette
		               -- the creature's own place, lo and hi 0)
		rungs = {},    -- scope -> { [spell] = { min, max } }: the spell ranges its edges read (Harvest's rungs)
		killed = {},   -- npc -> true: killed
		objects = {},  -- object -> map -> { [cell] = time }: first opened from there (loot, gossip or quest window), or its vignette stood there
		gathered = {}, -- object -> skill line: opened by a gathering cast (a loot window "herb" or "mine")
		friendly = {}, -- npc -> true: sighted friendly to the player
		attackable = {}, -- npc -> true: sighted while the player could attack it (any character)
		opened = {},   -- npc -> time: a window of it first opened (gossip, merchant, trainer, quest) or a quest handed in to it
		quest = {},    -- npc -> true: a quest window of it opened, a quest handed in to it, or a window of it listed quests
		lists = {},    -- npc -> { { time, character, whole, rows = { [quest] = "offer" | "active" | "ready" } }, ... }:
		               -- every window of it showing quests, whole when a gossip or greeting list hid none
		handins = {},  -- npc -> { [quest] = time }: its reward window of the quest first opened
		chars = {},    -- character -> its state as recorded: see Character below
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

-- A character's state as Harvest recorded it (f.chars[character]), each part a history the
-- state at any time is read from (T.State), whatever order the records arrive in (the journal
-- is read after the live records begin):
--   base     the time of its first set of quests turned in (Harvest's "done" line marked
--            base): before it, which quests it had turned in is unknown
--   turned   quest -> { { time, in }, ... }: entering (in) and leaving its set of quests turned in
--   levels, logs, profs   { { time, value }, ... }: its level; its quest log, { [quest] = "held" |
--            "ready" | "failed" }; its professions, { [skill line] = rank }
--   class, race, side     its class and race IDs and "A" or "H", from its session headers
local function character(f, id)
	if not id then return nil end
	local ch = f.chars[id]
	if not ch then
		ch = { turned = {}, levels = {}, logs = {}, profs = {} }
		f.chars[id] = ch
	end
	return ch
end
local SIDE = { Alliance = "A", Horde = "H" }
-- a list of IDs as Harvest writes it, "id,id"
local function each(v, fn)
	for id in (v or ""):gmatch("%d+") do fn(tonumber(id)) end
end
local function turned(ch, quest, time, now)
	local l = ch.turned[quest] or {}
	ch.turned[quest] = l
	l[#l + 1] = { time = time, ["in"] = now }
end

-- a bound of lo to hi yards from the record's place: in the list l unless one the same is
-- (has: its texts), true when added
local function bound(l, has, rec, lo, hi)
	local text = ("%s %s %s %s"):format(rec.x, rec.y, lo, hi)
	if has[text] then return false end
	has[text] = true
	l[#l + 1] = { x = rec.x, y = rec.y, lo = lo, hi = hi }
	return true
end
-- a sighting of creature npc no life names: lo to hi yards from the record's place
local function sight(f, npc, rec, lo, hi)
	if not (npc and rec.map and rec.x and rec.y) then return false end
	local maps = f.sights[npc] or {}
	f.sights[npc] = maps
	local s = maps[rec.map] or { has = {} }
	maps[rec.map] = s
	return bound(s, s.has, rec, lo, hi)
end
-- the life of one creature on the record's map, as scope (the UI session) numbers it: its GUID's
-- where a life line named one (one GUID across reloads is one life), seen at time t; and whether
-- that widened its times
local function life(f, scope, n, npc, rec, t)
	if not (scope and n and npc and rec.map and rec.x and rec.y) then return nil, false end
	local id = ("%s:%s"):format(scope, n)
	local key = ("%s:%s"):format(f.guids[id] or id, rec.map)
	local l = f.lives[key]
	if not l then
		l = { npc = npc, map = rec.map, bounds = {}, has = {} }
		f.lives[key] = l
		local of = f.livesOf[npc] or {}
		f.livesOf[npc] = of
		of[#of + 1] = l
	end
	local wider = false
	if t then
		if not l.first or t < l.first then l.first, wider = t, true end
		if not l.last or t > l.last then l.last, wider = t, true end
	end
	return l, wider
end
-- an edge's bounds go on the life being folded (T.Add's edge), without a closure an edge
local edgeLife, edgeRec, edgeChanged
local function addEdge(lo, hi)
	edgeChanged = bound(edgeLife.bounds, edgeLife.has, edgeRec, lo, hi) or edgeChanged
end
-- the cell of the record's own place (cellOf: T.Add's)
local function cellOfRec(cellOf, rec)
	return rec.map and rec.x and cellOf(rec.map, rec.x, rec.y)
end
-- the interaction distances' bounds of near (Harvest's bits): within each one set, past each one not
local function nearBounds(near, add)
	for i, yards in ipairs(T.NEAR) do
		if near % (2 ^ i) >= 2 ^ (i - 1) then add(0, yards[2]) else add(yards[1], math.huge) end
	end
end
-- an edge's spell ranges: { [spell] = 1 within, 0 beyond }, a table live or "id:n,..." read back
local function ranges(v)
	if type(v) == "table" then return v end
	local out = {}
	for spell, n in tostring(v or ""):gmatch("(%d+):(%d+)") do out[tonumber(spell)] = tonumber(n) end
	return out
end

-- Fold one of Harvest's records (Model.lua's shape, as Harvest.On hands it over or
-- Records.lua reads it back) into facts f: cellOf(map, x, y) is the cell holding a point (nil
-- off a gridded map), time the server's when it was written, who the character its session
-- header names, reach the nameplates' distance then (yards; its header's nameplateMaxDistance),
-- scope the UI session its lives are numbered in (a login or reload begins one).
-- True when anything the rules read changed.
function T.Add(f, rec, cellOf, time, who, reach, scope)
	local kind = rec.kind
	if kind == "session" then
		local ch = character(f, rec.character or who)
		if not (ch and time) then return false end
		ch.class, ch.race, ch.side = tonumber(rec.class) or ch.class, tonumber(rec.race) or ch.race, SIDE[rec.faction] or ch.side
		if tonumber(rec.level) then ch.levels[#ch.levels + 1] = { time = time, value = tonumber(rec.level) } end
		local prof = {}
		if type(rec.prof) == "table" then
			for line, rank in pairs(rec.prof) do prof[tonumber(line)] = tonumber(rank) end
		else
			for line, rank in tostring(rec.prof or ""):gmatch("(%d+):(%d+)") do prof[tonumber(line)] = tonumber(rank) end
		end
		ch.profs[#ch.profs + 1] = { time = time, value = prof }
		return true
	elseif kind == "skill" then
		-- a rank changed since the header (Harvest's Skills.lua): the ranks from then on
		local ch = character(f, who)
		if not (ch and time and rec.line and rec.rank) then return false end
		local prof = {}
		for line, rank in pairs(ch.profs[#ch.profs] and ch.profs[#ch.profs].value or {}) do prof[line] = rank end
		prof[rec.line] = rec.rank
		ch.profs[#ch.profs + 1] = { time = time, value = prof }
		return true
	elseif kind == "done" or kind == "level" or kind == "log" then
		local ch = character(f, who)
		if not (ch and time) then return false end
		if kind == "level" then
			if not rec.level then return false end
			ch.levels[#ch.levels + 1] = { time = time, value = rec.level }
		elseif kind == "log" then
			local log = {}
			for _, row in ipairs(rec.rows or {}) do
				if row.quest then log[row.quest] = row.state end
			end
			ch.logs[#ch.logs + 1] = { time = time, value = log }
		else
			local changed = false
			if rec.base and not (ch.base and ch.base <= time) then ch.base, changed = time, true end
			local function mark(q, now)
				turned(ch, q, time, now)
				changed = true
			end
			each(rec.add, function(q) mark(q, true) end)
			each(rec.drop, function(q) mark(q, false) end)
			return changed
		end
		return true
	elseif kind == "unit" then
		local b = (rec.reaction or 0) >= FRIENDLY and set(f.friendly, rec.npc, true)
		local c = rec.attack and set(f.attackable, rec.npc, true)
		-- one sighting, no life: within the plates' reach (and T.PLATE) for a nameplate, and the
		-- interaction distances' bounds when read (T.NEAR); nothing without a bound on how far
		local lo, hi = 0, rec.via == "plate" and reach and reach > 0 and reach + T.PLATE or math.huge
		if rec.near then nearBounds(rec.near, function(a, z) lo, hi = math.max(lo, a), math.min(hi, z) end) end
		local a = hi < math.huge and sight(f, rec.npc, rec, lo, hi)
		return a or b or c or false
	elseif kind == "edge" then
		-- one life's bounds at an edge (Harvest's Edges.lua), none during a loading screen: within
		-- the plates' reach while it has a plate (every edge but its going), the interaction
		-- distances' and the spell ranges' bounds as read (T.NEAR, T.RANGE: a range with a minimum
		-- bounds only from within, being beyond it two places at once)
		if rec.loading then return false end
		local l, wider = life(f, scope, rec.life, rec.npc, rec, time)
		if not l then return false end
		edgeLife, edgeRec, edgeChanged = l, rec, wider
		if rec.edge ~= "out" and reach and reach > 0 then addEdge(0, reach + T.PLATE) end
		if rec.near then nearBounds(rec.near, addEdge) end
		local rungs = f.rungs[scope]
		if rungs then
			for spell, n in pairs(ranges(rec.range)) do
				local r = rungs[spell]
				if r and n == 1 then
					addEdge(r.min > 0 and r.min + T.RANGE[1] or 0, r.max + T.RANGE[2])
				elseif r and n == 0 and r.min == 0 then
					addEdge(r.max + T.RANGE[1], math.huge)
				end
			end
		end
		edgeLife, edgeRec = nil, nil
		return edgeChanged
	elseif kind == "life" then
		-- the GUID of a life Harvest numbered in this UI session: its edges and windows from here
		-- on go on the GUID's life (Edges.lua writes it before the life's first edge)
		if not (scope and rec.life and rec.guid) then return false end
		f.guids[("%s:%s"):format(scope, rec.life)] = rec.guid
		return false
	elseif kind == "rungs" then
		-- read only as later edges are folded: no question changes with it
		if not scope then return false end
		local rungs = {}
		for _, row in ipairs(rec.rows or {}) do
			if row.spell and row.min and row.max then rungs[row.spell] = { min = row.min, max = row.max } end
		end
		f.rungs[scope] = rungs
		return false
	elseif kind == "dialog" then
		if rec.src == "object" then return mark(f.objects, rec.id, rec.map, cellOfRec(cellOf, rec), time) end
		if rec.src ~= "npc" then return false end
		-- within a window's reach (T.WINDOW): of its life when the line names one, else a sighting
		local l, wider = life(f, scope, rec.life, rec.id, rec, time)
		local a
		if l then a = bound(l.bounds, l.has, rec, 0, T.WINDOW) or wider else a = sight(f, rec.id, rec, 0, T.WINDOW) end
		local b = not f.opened[rec.id] and set(f.opened, rec.id, time)
		local c = rec.what == "quest" and set(f.quest, rec.id, true)
		return a or b or c or false
	elseif kind == "vendor" or kind == "trainer" then
		local a = sight(f, rec.npc, rec, 0, T.WINDOW)
		local b = not f.opened[rec.npc] and set(f.opened, rec.npc, time)
		-- rows unknown (a line's "-") are no list read; "." is one known empty
		local whole = rec.hid == nil and (kind == "vendor" or rec.filtered == false)
		local c = rec.rows ~= nil and list(f[kind], rec.npc, whole, #rec.rows, time)
		return a or b or c
	elseif kind == "offer" then
		if rec.src ~= "npc" then return false end
		if not f.opened[rec.id] then f.opened[rec.id] = time end
		local rows = {}
		for _, row in ipairs(rec.rows or {}) do
			if row.quest then
				rows[row.quest] = row.state
				f.quest[rec.id] = true
			end
		end
		local l = f.lists[rec.id] or {}
		f.lists[rec.id] = l
		-- whole: a list of all it has for the character (a gossip or greeting window hiding none),
		-- never a window of one quest (its detail, progress or reward window)
		l[#l + 1] = { time = time, character = who, whole = (rec.window == "gossip" or rec.window == "greeting") and rec.hid == nil, rows = rows }
		return true
	elseif kind == "handin" then
		if rec.src ~= "npc" then return false end
		local a = not f.opened[rec.id] and set(f.opened, rec.id, time)
		local c = false
		local h = f.handins[rec.id] or {}
		if rec.quest and time and not (h[rec.quest] and h[rec.quest] <= time) then
			f.handins[rec.id] = h
			h[rec.quest], c = time, true
		end
		return set(f.quest, rec.id, true) or a or c
	elseif kind == "loot" then
		if rec.src ~= "object" then return false end
		local a = mark(f.objects, rec.id, rec.map, cellOfRec(cellOf, rec), time)
		local line = GATHER[rec.window]
		return line and set(f.gathered, rec.id, line) or a
	elseif kind == "vignette" then
		if rec.src == "object" then return mark(f.objects, rec.id, rec.map, cellOfRec(cellOf, rec), time) end
		return rec.src == "npc" and sight(f, rec.id, rec, 0, 0) or false
	elseif kind == "kill" then
		-- a kill says nothing of where its creature stood (a spell reaches it from afar)
		f.kills[rec.k] = { npc = rec.npc, solo = rec.group == 0 }
		f.killed[rec.npc] = true
		return true
	elseif kind == "corpse" then
		return set(f.result, rec.k, rec.result)
	end
	return false
end

-- What a record T.Add folded can change of the questions: "npc", its creature's ID (only that
-- creature's questions: T.Creature); "objects" (the objects' questions: T.Objects); "chars" (a
-- character's recorded state: the questions of the creatures a context's reads(id) names); nil for nothing
local NPC_ID = { unit = "npc", edge = "npc", vendor = "npc", trainer = "npc", kill = "npc",
	dialog = "id", offer = "id", handin = "id", vignette = "id" }
local CHARS = { session = true, skill = true, done = true, level = true, log = true }
function T.Touched(f, rec)
	local kind = rec.kind
	if CHARS[kind] then return "chars" end
	if kind == "corpse" then
		local kill = f.kills[rec.k]
		return kill and "npc", kill and kill.npc
	end
	if kind == "loot" or rec.src == "object" then return "objects" end
	local field = NPC_ID[kind]
	if field and rec[field] then return "npc", rec[field] end
	return nil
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

-- the value of a history ({ { time, value }, ... }) at time t: the latest at or before it, the
-- last folded of equal times; nil when none is
local function at(l, t)
	local best
	for _, e in ipairs(l) do
		if e.time <= t and (not best or e.time >= best.time) then best = e end
	end
	return best and best.value, best and best.time
end

-- A character's state at time t, as Harvest recorded it: nil when it is unknown (no set of
-- quests turned in recorded by then: T4's "unknown", which counts for and against nothing);
-- else { past = fn(quest) (in its set of quests turned in), since = fn(quest) (the time it
-- last entered that set), log, level, class, race, side, prof, time = t }.
function T.State(ch, t)
	if not (ch and ch.base and t and ch.base <= t) then return nil end
	local level = at(ch.levels, t)
	if not level then return nil end
	local function last(quest)
		local best
		for _, e in ipairs(ch.turned[quest] or {}) do
			if e.time <= t and (not best or e.time >= best.time) then best = e end
		end
		return best
	end
	return {
		past = function(quest)
			local e = last(quest)
			return e ~= nil and e["in"]
		end,
		since = function(quest)
			local e = last(quest)
			return e and e["in"] and e.time or nil
		end,
		log = at(ch.logs, t) or {}, level = level, class = ch.class, race = ch.race, side = ch.side,
		prof = at(ch.profs, t) or {}, time = t,
	}
end

-- the time a character's level first reached n, at or before t (nil: not by then)
local function reached(ch, n, t)
	local first
	for _, e in ipairs(ch.levels) do
		if e.time <= t and e.value >= n and (not first or e.time < first) then first = e.time end
	end
	return first
end

-- The availability rule: what quest c (S.Quest's conditions; nil when the database lacks it:
-- no condition known) is for a character in state s (T.State's). One of
--   "closed"  never for this character: another side, race or class, or a quest whose taking
--             closes it is held or turned in
--   "held", "ready"   in its log ("failed" counts as held)
--   "past"    turned in, and not repeatable by the database's word
--   "before"  a condition it names is not met yet: its level, every quest of all, one of any,
--             its parent in the log, a profession's rank
--   "open"    none of those: possible, as far as the database's conditions go
-- and the conditions that decided it: { { what = "side" | "race" | "class" | "closedBy" |
-- "level" | "all" | "any" | "parent" | "skill", quest | quests | level | skill, rank }, ... }.
-- A standing the database names is never a condition here (its rewards', by its word: D8).
function T.Possible(c, s, quest)
	c = c or {}
	local why = {}
	if c.side and s.side and c.side ~= s.side then why[#why + 1] = { what = "side" } end
	if c.races and s.race and not c.races[s.race] then why[#why + 1] = { what = "race" } end
	if c.classes and s.class and not c.classes[s.class] then why[#why + 1] = { what = "class" } end
	for _, q in ipairs(c.closedBy or {}) do
		if s.past(q) or s.log[q] then why[#why + 1] = { what = "closedBy", quest = q } end
	end
	if #why > 0 then return "closed", why end
	local logged = s.log[quest]
	if logged then return logged == "ready" and "ready" or "held", why end
	if s.past(quest) and not c.repeatable then return "past", why end
	if c.min and s.level < c.min then why[#why + 1] = { what = "level", level = c.min } end
	for _, q in ipairs(c.all or {}) do
		if not s.past(q) then why[#why + 1] = { what = "all", quest = q } end
	end
	if c.any then
		local one = false
		for _, q in ipairs(c.any) do one = one or s.past(q) end
		if not one then why[#why + 1] = { what = "any", quests = c.any } end
	end
	if c.parent and not s.log[c.parent] then why[#why + 1] = { what = "parent", quest = c.parent } end
	if c.skill and not ((s.prof[c.skill] or 0) >= (c.rank or 1)) then why[#why + 1] = { what = "skill", skill = c.skill, rank = c.rank } end
	if #why > 0 then return "before", why end
	return "open", why
end

-- The order a cell's questions are listed in: open ones first, then by kind, then by ID
T.ORDER = { ground = 1, levels = 2, sells = 3, teaches = 4, offers = 5, now = 6, handin = 7, quest = 8,
	window = 9, object = 10, node = 11, drops = 12, moves = 13 }
function T.Before(a, b)
	if (a.open == true) ~= (b.open == true) then return a.open == true end
	if a.kind ~= b.kind then return T.ORDER[a.kind] < T.ORDER[b.kind] end
	local x, y = a.npc or a.object or 0, b.npc or b.object or 0
	if x ~= y then return x < y end
	return a.key < b.key
end

-- A list of bounds in yards on map m (yards(b) each: cons), the tightest, and the place where
-- every one holds (p: G.Region; nil when none does or none bounds how far), kept for each list
-- while it grows no longer: a life's bounds only grow, and its creature's questions are made
-- again at each of its records
local regions = setmetatable({}, { __mode = "k" })
local singles = setmetatable({}, { __mode = "k" }) -- a sighting's bound -> its list of one, kept as regions' key
local function solved(bounds, m, yards, pace)
	local c = regions[bounds]
	if c and c.n == #bounds and c.m == m then return c end
	local cons, tight, p = {}, nil, nil
	for i, b in ipairs(bounds) do
		cons[i] = yards(b)
		if not tight or cons[i].hi < tight.hi then tight = cons[i] end
	end
	if tight and tight.hi < math.huge then
		if #cons == 1 then
			p = cons[1].lo <= cons[1].hi and { x = cons[1].x, y = cons[1].y, r = cons[1].hi } or nil
		else
			p = HarvestChecklist.Grid.Region(cons, pace)
		end
		-- the rounding the spot test allows (T.SPOT): the tightest bound's, which the place lies in
		if p then p.e = tight.e or 0 end
	end
	c = { n = #bounds, m = m, cons = cons, tight = tight, p = p }
	regions[bounds] = c
	return c
end

local function count(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

-- Where creature id stands on map (m: its size in yards, { w, h }), from Harvest's records alone:
-- each life's place, where all its bounds hold (G.Region), and each sighting no life names its
-- own. Inside a place, the one spawn spawnsOf(id) gives there is where it stands (Sources.lua's
-- database for the map; nil for none: the Compendium's, which shows only what Harvest saw); a
-- place holding a smaller one of the same creature says nothing that one does not, and is left
-- out. pace, when given, is called after each life and sighting (the Compendium yields there, so
-- one creature's first solve spreads over frames). What is left, { spots, areas, patches, moved,
-- atOnce }:
--   spots    places no wider than T.SPOT ({ x, y, r } yards): where it stands; the spots of one ID
--            that overlap are one spot (the tightest of them), as many as the distinct spots it
--            stands on
--   areas    the wider places: where it may stand
--   patches  the lives whose bounds share no point moved while watched (proven): where each was at
--            each moment Harvest read it (the bounds one record set, from one place of the
--            player's), all of them where it roams, a patch inside another left out; nil when
--            none did. moved is whether one did, and atOnce then how many of it were seen at once
--            at most: lives of it seen over times that overlap, which only lives on one layer can
--            (each layer's copy has its own GUID)
local function before(a, b)
	if a.r ~= b.r then return a.r < b.r end
	if a.x ~= b.x then return a.x < b.x end
	return a.y < b.y
end
local function apart(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end
local BUCKET = 20 -- yards: the side of the squares T.Places finds a place's neighbours in
-- the most lives of a list seen over times that overlap: a sweep of their first and last
local function atOnce(lives)
	local ends = {}
	for _, l in ipairs(lives) do
		if l.first then
			ends[#ends + 1] = { t = l.first, d = 1 }
			ends[#ends + 1] = { t = l.last, d = -1 }
		end
	end
	table.sort(ends, function(a, b)
		if a.t ~= b.t then return a.t < b.t end
		return a.d > b.d -- one life's start before another's end at the same second: both seen then
	end)
	local n, most = 0, 1
	for _, e in ipairs(ends) do
		n = n + e.d
		if n > most then most = n end
	end
	return most
end
function T.Places(f, map, m, id, spawnsOf, pace)
	local G = HarvestChecklist.Grid
	-- a bound in yards; a place in whole thousandths (as Harvest wrote every one before schema
	-- 14) was rounded up to half of one each way, which widens it by that much
	local rounded = math.sqrt(m.w * m.w + m.h * m.h) / 2000
	local function yards(b)
		local e = (b.x % 1 == 0 and b.y % 1 == 0) and rounded or 0
		return { x = b.x / 1000 * m.w, y = b.y / 1000 * m.h, lo = math.max(0, b.lo - e), hi = b.hi + e, e = e }
	end
	local places, patches = {}, {}
	local function placed(bounds)
		local s = solved(bounds, m, yards, pace)
		local cons, tight, p = s.cons, s.tight, s.p
		if not tight or tight.hi == math.huge then return end -- no bound on how far: no place
		if not p then
			-- moved: where it was at each record, its bounds then (one moment's, all round the one
			-- place the player stood: the circle of the nearest, none when they share no point)
			if not s.patches then
				local by, order = {}, {}
				for _, c in ipairs(cons) do
					local k = c.x .. " " .. c.y
					local a = by[k]
					if not a then
						a = { x = c.x, y = c.y, lo = 0, r = math.huge }
						by[k], order[#order + 1] = a, a
					end
					a.lo, a.r = math.max(a.lo, c.lo), math.min(a.r, c.hi)
				end
				s.patches = {}
				for _, a in ipairs(order) do
					if a.r < math.huge and a.lo <= a.r then s.patches[#s.patches + 1] = { x = a.x, y = a.y, r = a.r } end
				end
			end
			for _, r in ipairs(s.patches) do patches[#patches + 1] = r end
			return true
		end
		if p.r > 0 and spawnsOf then
			local one
			for _, sp in ipairs(spawnsOf(id) or {}) do
				if G.Inside(cons, sp.x, sp.y) then
					if one then one = nil break end
					one = sp
				end
			end
			if one then p = { x = one.x, y = one.y, r = 0 } end
		end
		places[#places + 1] = p
	end
	local moved = false
	local mine = {}
	for _, l in ipairs(f.livesOf[id] or {}) do
		if l.map == map then
			mine[#mine + 1] = l
			moved = placed(l.bounds) or moved
			if pace then pace() end
		end
	end
	local maps = f.sights[id]
	for _, b in ipairs(maps and maps[map] or {}) do
		local one = singles[b] or { b }
		singles[b] = one
		placed(one)
		if pace then pace() end
	end
	-- smallest first, each kept unless one kept already lies inside it (the same circle again
	-- among them). Each looks only at the places near it (BUCKET yards squares): a place inside
	-- another has its middle within the other's radius, and spots that overlap are within two
	-- spots' widths (all against all took 100 ms for the guards' 665 places, 2026-12-04)
	table.sort(places, before)
	local kept, near = {}, {}
	local function bucket(x, y) return math.floor(x / BUCKET) .. " " .. math.floor(y / BUCKET) end
	local function around(p, r, fn)
		for i = math.floor((p.x - r) / BUCKET), math.floor((p.x + r) / BUCKET) do
			for j = math.floor((p.y - r) / BUCKET), math.floor((p.y + r) / BUCKET) do
				for _, b in ipairs(near[i .. " " .. j] or {}) do
					if fn(b) then return true end
				end
			end
		end
		return false
	end
	for _, a in ipairs(places) do
		if not around(a, a.r, function(b) return b.r <= a.r and apart(a, b) + b.r <= a.r end) then
			kept[#kept + 1] = a
			local k = bucket(a.x, a.y)
			near[k] = near[k] or {}
			table.insert(near[k], a)
		end
	end
	-- the spots that overlap one another: one spot, the tightest of them (kept is smallest first)
	local function spot(a) return a.r <= T.SPOT + (a.e or 0) end
	local spots, areas, joined = {}, {}, {}
	near = {}
	local index = {}
	for i, a in ipairs(kept) do
		if spot(a) then
			index[a] = i
			local k = bucket(a.x, a.y)
			near[k] = near[k] or {}
			table.insert(near[k], a)
		end
	end
	for i, a in ipairs(kept) do
		if spot(a) and not joined[i] then
			joined[i] = true
			local group, n = { a }, 1
			while n <= #group do
				local g = group[n]
				around(g, 2 * (T.SPOT + rounded), function(b)
					if not joined[index[b]] and apart(g, b) <= g.r + b.r then
						joined[index[b]] = true
						group[#group + 1] = b
					end
				end)
				n = n + 1
			end
			spots[#spots + 1] = a
		end
	end
	for _, a in ipairs(kept) do
		if not spot(a) then areas[#areas + 1] = a end
	end
	local whole
	if #patches > 0 then
		-- a patch inside another adds nothing to where it roams: widest first, each kept unless
		-- a kept one holds it
		table.sort(patches, function(a, b)
			if a.r ~= b.r then return a.r > b.r end
			if a.x ~= b.x then return a.x < b.x end
			return a.y < b.y
		end)
		whole = {}
		for _, a in ipairs(patches) do
			local inside = false
			for _, b in ipairs(whole) do
				if apart(a, b) + a.r <= b.r then inside = true break end
			end
			if not inside then whole[#whole + 1] = a end
		end
	end
	return { spots = spots, areas = areas, patches = whole, moved = moved, atOnce = moved and atOnce(mine) or nil }
end

-- Every question of map's cells but the ground's own: { [cell] = { question, ... } }, each
-- list in T.Before's order, about the things Harvest saw there. m: the map's size in yards,
-- { w, h }; known: the database's facts by ID, { npc = fn(id), object = fn(id), quest =
-- fn(id), starts = fn(npc), ends = fn(npc), title = fn(quest), spawns = fn(id) } (Sources.lua;
-- quest, starts and ends nil without a database), nil for an ID it lacks or without one:
--   npc(id) = { vendor, trainer, class (a class trainer's), quest (gives or takes one),
--                faction (its side: "A", "H", "AH" for both; nil for neither), after (the
--                quest after which it sells) }
--   object(id) = { gather (a gathering node's skill line: 182 Herbalism, 186 Mining, 356 Fishing) }
--   quest(id) = Sources.lua's S.Quest; starts(npc), ends(npc) = { quest, ... }; title(quest) = its
--                title when the game has it; spawns(id) = its spawn points on this map, { { x, y }, ...
--                } in yards east and south of its top left
-- who: the character (T4: what it cannot open is not asked of it): { faction = "A" | "H",
-- class = "DRUID", flagged = fn(quest) (the quest completed), character (its ID, f.chars'),
-- now (the server's time) }.
-- A question: { kind (T.ORDER's), key (the same question in every cell it is listed in has the
-- same key; a creature's is one table in each), npc | object, ask (the question, in words), why
-- (where it comes from), open (true while no record answers it), how (open: the record that
-- would), answer and when (answered: what the record said, and the server's time it was
-- written, when known), have and want (drops: resolved corpses), gather (node: its skill line),
-- visits (offers: the giver's lists read, see giver below), atLeast (moves: lives of it seen at
-- once) }. Where a creature stands is its things' (ctx.creature, below), never its questions'.
-- T.Map makes them all at once, and the creatures' things (by key); a context (T.Context, what
-- every creature's questions read, made once) makes them one creature's at a time (T.Creature:
-- its questions by cell, and its things) and the objects' (T.Objects), so a record changes only
-- what it touches (T.Touched): those lists merged are T.Map's.
function T.Context(f, map, m, known, who)
	local ctx = {}
	local out -- the questions being made, by cell: one creature's, or the objects'
	local none = function() return nil end
	local npcOf = known and known.npc or none
	local objectOf = known and known.object or none
	local resolved = T.Resolved(f)
	local giver, names
	local function add(cell, q)
		local l = out[cell] or {}
		out[cell] = l
		l[#l + 1] = q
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

	-- A quest giver's (and taker's) quests, by the character's state (T.State) at each list of
	-- it read and now (docs/proposals/checklist-quest-states.md 5): what the database says it
	-- gives and takes (known.quest, .starts, .ends; none without a database) against what its
	-- windows showed. Its questions, the same in every cell it stands in:
	--   now     what it offers now: some quest it gives is possible for this character now
	--           (T.Possible's "open"), was never seen offered by it, and no list of it was read
	--           while that quest was possible for whoever read it. Asked once it has been read at
	--           all (before, its "offers" question asks). Answered by a list read while each was
	--           possible, whatever it showed
	--   handin  its reward window of a quest ready in the log now, when the database says it
	--           takes the quest or its list showed it in the log; answered by that window
	--           (Harvest's handin), the quest shown ready in its list, or a whole list read while
	--           it was ready
	--   quest   facts only: the database and its lists disagree (in a list read while possible by
	--           the database, it was not; it was offered while the database had it otherwise, or
	--           the database does not know it, or names other givers)
	-- and every list read (visits: when, mine (this character's), listed, and what was possible
	-- for the character then by the database, its level and how many quests it had turned in;
	-- nil while its quests were not on record).
	local questOf = known and known.quest
	local startsOf = known and known.starts or none
	local endsOf = known and known.ends or none
	local titleOf = known and known.title or none
	local now = T.State(f.chars[who.character], who.now)
	local function name(q)
		local c = questOf and questOf(q)
		return (c and c.title) or titleOf(q) or ("quest " .. q)
	end
	names = function(list)
		local out = {}
		for i, q in ipairs(list) do out[i] = name(q) end
		return table.concat(out, ", ")
	end
	local function words(w)
		if w.what == "level" then return ("level %d"):format(w.level) end
		if w.what == "all" then return "after " .. name(w.quest) end
		if w.what == "any" then return "after one of " .. names(w.quests) end
		if w.what == "parent" then return ("with %s in the log"):format(name(w.quest)) end
		if w.what == "skill" then return ("skill line %d at %d"):format(w.skill, w.rank or 1) end
		if w.what == "closedBy" then return "closed by taking " .. name(w.quest) end
		return ("another %s's"):format(w.what)
	end
	local states = {}
	local function stateOf(l)
		if states[l] == nil then states[l] = T.State(f.chars[l.character], l.time) or false end
		return states[l] or nil
	end
	local function turnedAt(l, s)
		local n = 0
		for q in pairs(f.chars[l.character].turned) do
			if s.past(q) then n = n + 1 end
		end
		return n
	end
	local givers = {}
	giver = function(id)
		if givers[id] then return givers[id] end
		local lists = f.lists[id] or {}
		local whole = {}
		for _, l in ipairs(lists) do
			if l.whole then whole[#whole + 1] = l end
		end
		table.sort(whole, function(a, b) return a.time < b.time end)
		local starts = questOf and startsOf(id) or {}
		local gives, shown = {}, {}
		for _, q in ipairs(starts) do gives[q] = true end
		for _, l in ipairs(lists) do
			for q, state in pairs(l.rows) do
				if state == "offer" then shown[q] = true end
			end
		end
		local g = { whole = whole, visits = {}, possible = {}, questions = {} }
		-- quest -> { absent, reads, when, odd = { [words] = true } }; quest -> the latest read covering it
		local facts, cover = {}, {}
		local function fact(q)
			facts[q] = facts[q] or { absent = 0, reads = 0, when = 0, odd = {} }
			return facts[q]
		end
		for _, l in ipairs(whole) do
			local s = stateOf(l)
			local listed, possible, qs = {}, {}, {}
			for q in pairs(l.rows) do qs[#qs + 1] = q end
			table.sort(qs)
			for _, q in ipairs(qs) do
				listed[#listed + 1] = name(q) .. (l.rows[q] ~= "offer" and (" (%s)"):format(l.rows[q]) or "")
			end
			if s then
				for _, q in ipairs(starts) do
					if T.Possible(questOf(q), s, q) == "open" then
						possible[#possible + 1] = q
						cover[q] = l.time
						local x = fact(q)
						x.reads = x.reads + 1
						if not l.rows[q] then x.absent, x.when = x.absent + 1, math.max(x.when, l.time) end
					end
				end
			end
			g.visits[#g.visits + 1] = { when = l.time, mine = l.character == who.character, listed = table.concat(listed, ", "),
				possible = s and questOf and names(possible) or nil, level = s and s.level or nil, turned = s and turnedAt(l, s) or nil }
		end
		if questOf then
			for _, l in ipairs(lists) do
				for q, state in pairs(l.rows) do
					local odd
					if state == "offer" then
						local c, s = questOf(q), stateOf(l)
						if not c then
							odd = "though the database does not know it"
						elseif not gives[q] then
							odd = "though the database names other givers"
						elseif s then
							local st, why = T.Possible(c, s, q)
							if st == "past" then
								odd = "after it was turned in, though the database does not call it repeatable"
							elseif st == "held" or st == "ready" then
								odd = "while it was in the log"
							elseif st ~= "open" then
								local w = {}
								for i, x in ipairs(why) do w[i] = words(x) end
								odd = "though the database says " .. table.concat(w, ", ")
							end
						end
					end
					if odd then
						local x = fact(q)
						x.odd[odd] = true
						x.when = math.max(x.when, l.time)
					end
				end
			end
		end
		for q, x in pairs(facts) do
			local parts = {}
			if x.absent > 0 then
				parts[1] = ("not in its list on %d of %d reads while possible by the database"):format(x.absent, x.reads)
			end
			local odd = {}
			for w in pairs(x.odd) do odd[#odd + 1] = w end
			table.sort(odd)
			for _, w in ipairs(odd) do parts[#parts + 1] = "offered " .. w end
			if #parts > 0 then
				g.questions[#g.questions + 1] = { kind = "quest", key = ("quest:%d:%d"):format(id, q), ask = "whether it offers " .. name(q),
					why = "what the database says against what its window showed; each is kept, neither called wrong",
					answer = table.concat(parts, "; "), when = x.when }
			end
		end
		if now then
			local uncovered, latest = {}, nil
			for _, q in ipairs(starts) do
				if not shown[q] and T.Possible(questOf(q), now, q) == "open" then
					g.possible[#g.possible + 1] = q
					if cover[q] then latest = math.max(latest or 0, cover[q]) else uncovered[#uncovered + 1] = q end
				end
			end
			local last = whole[#whole]
			if last and #g.possible > 0 then
				local q = { kind = "now", key = "now:" .. id }
				if #uncovered > 0 then
					local ch, phrases, said = f.chars[who.character], {}, {}
					local function say(p)
						if not said[p] then said[p], phrases[#phrases + 1] = true, p end
					end
					for _, u in ipairs(uncovered) do
						local c = questOf(u) or {}
						for _, p in ipairs(c.all or {}) do
							local t = now.since(p)
							if t and t > last.time then say("turned in " .. name(p)) end
						end
						local first
						for _, p in ipairs(c.any or {}) do
							local t = now.since(p)
							if t and (not first or t < first.t) then first = { t = t, q = p } end
						end
						if first and first.t > last.time then say("turned in " .. name(first.q)) end
						local t = c.min and reached(ch, c.min, who.now)
						if t and t > last.time then say(("reached level %d"):format(c.min)) end
					end
					q.ask = #phrases > 0 and ("what it offers now that you have %s"):format(table.concat(phrases, " and ")) or "what it offers now"
					q.why = "possible for you now by the database, never seen in its list, and no list of it read while possible: " .. names(uncovered)
					q.open, q.how = true, "its quest list read (gossip or greeting), every quest's ID: whatever it shows"
				else
					q.ask, q.why = "what it offers now", "possible for you now by the database: " .. names(g.possible)
					q.answer, q.when = "its list read while each was possible", latest
				end
				g.questions[#g.questions + 1] = q
			end
			local takes = {}
			for _, q in ipairs(questOf and endsOf(id) or {}) do takes[q] = "the database says it takes it" end
			for _, l in ipairs(lists) do
				for q, state in pairs(l.rows) do
					if state ~= "offer" then takes[q] = takes[q] or "its list showed it in the log" end
				end
			end
			for q, from in pairs(takes) do
				if now.log[q] == "ready" then
					local h = { kind = "handin", key = ("handin:%d:%d"):format(id, q), ask = ("what its hand-in window of %s shows"):format(name(q)),
						why = ("%s is ready in your log; %s"):format(name(q), from) }
					local window = f.handins[id] and f.handins[id][q]
					local ready, read
					for _, l in ipairs(lists) do
						if l.rows[q] == "ready" and not (ready and ready.time >= l.time) then ready = l end
						local s = l.whole and stateOf(l)
						if s and s.log[q] == "ready" and not (read and read.time >= l.time) then read = l end
					end
					if window then
						h.answer, h.when = "its reward window opened", window
					elseif ready then
						h.answer, h.when = "shown ready in its list", ready.time
					elseif read then
						h.answer = read.rows[q] and ("its list read while it was ready in the log showed it %s"):format(read.rows[q])
							or "not in its list read while it was ready in the log"
						h.when = read.time
					else
						h.open, h.how = true, ("speaking to it with %s ready: its reward window shows, nothing chosen"):format(name(q))
					end
					g.questions[#g.questions + 1] = h
				end
			end
		end
		givers[id] = g
		return g
	end

	-- creature id's questions, the same ones in every cell it is listed in (its questions are of
	-- the creature, not of a place); at least, when some life of it moved while watched, how many
	-- of it were seen at once
	local function npc(id, atLeast)
		local info = npcOf(id)
		local qs = {}
		local function ask(q)
			q.npc = id
			qs[#qs + 1] = q
		end
		if info and info.faction and not (who.faction and info.faction:find(who.faction, 1, true)) then return qs end -- not this side's (T4)
		if atLeast then
			ask({ kind = "moves", key = "moves:" .. id, ask = "whether it stands still", atLeast = atLeast,
				why = "a life's bounds from its edges share no point: it moved while watched, so where it roams is drawn, never a spot",
				answer = ("it wanders; at least %d seen at once"):format(atLeast) })
		end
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
			local g = giver(id)
			local q = { kind = "offers", key = "offers:" .. id, ask = "which quests it offers",
				why = f.quest[id] and "it gives or takes quests" or "listed as giving or taking quests", visits = g.visits }
			local o = g.whole[#g.whole]
			if o then
				q.answer, q.when = ("listed %d quests"):format(count(o.rows)), o.time
			else
				q.open, q.how = true, "its window listing its quests (gossip or greeting), every quest's ID read"
				if #g.possible > 0 then q.why = q.why .. "; possible for you now by the database: " .. names(g.possible) end
			end
			ask(q)
			for _, x in ipairs(g.questions) do
				local copy = {}
				for k, v in pairs(x) do copy[k] = v end
				ask(copy)
			end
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
		-- what it drops: asked of a creature the player could attack or killed
		if f.attackable[id] or f.killed[id] then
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
		return qs
	end

	-- Creatures, one ID at a time: its questions are the creature's, listed once in every cell one
	-- of its things overlaps; its things are where it stands (T.Places, with the database's one
	-- spawn inside a place):
	--   spot   a place no wider than T.SPOT: where it stands, a pin
	--   area   a wider place: where it may stand, drawn only while its row has the cursor
	--   roams  where it roams (it moved while watched): one patch of every place it was; never a
	--          spot. Its "moves" fact says how many of it were seen at once at most
	local G = HarvestChecklist.Grid
	local spawnsOf = known and known.spawns or none
	local function home(x, y) return G.Cell(m, math.max(0, math.min(x, m.w)), math.max(0, math.min(y, m.h))) end

	-- creature id's questions on the map, by cell, and its things ({ key, kind, npc, x, y, r (spot,
	-- area), patches (roams: { { x, y, r }, ... }), cell (the one its middle, or its first patch's,
	-- lies in), questions (its, T.Before's order), open (how many of them are) })
	function ctx.creature(id)
		out = {}
		local placed = T.Places(f, map, m, id, spawnsOf)
		local qs = npc(id, placed.atOnce)
		local things = {}
		if #qs == 0 then return out, things end
		table.sort(qs, T.Before)
		local open = 0
		for _, q in ipairs(qs) do
			if q.open then open = open + 1 end
		end
		local cells = {}
		local function over(x, y, r)
			if r > 0 then
				G.Under(m, x, y, r, function(cell) cells[cell] = true end)
			else
				local c = home(x, y)
				if c and x >= 0 and y >= 0 and x <= m.w and y <= m.h then cells[c] = true end
			end
		end
		local function thing(kind, key, x, y, r)
			local t = { key = ("npc:%d:%s"):format(id, key), kind = kind, npc = id, x = x, y = y, r = r, cell = home(x, y),
				questions = qs, open = open }
			things[#things + 1] = t
			return t
		end
		for _, a in ipairs(placed.spots) do
			thing("spot", ("spot:%.1f,%.1f"):format(a.x, a.y), a.x, a.y, a.r)
			over(a.x, a.y, a.r)
		end
		for _, a in ipairs(placed.areas) do
			thing("area", ("area:%.1f,%.1f,%.1f"):format(a.x, a.y, a.r), a.x, a.y, a.r)
			over(a.x, a.y, a.r)
		end
		if placed.patches then
			local p = placed.patches[1]
			local t = thing("roams", "roams", p.x, p.y, nil)
			t.patches = placed.patches
			for _, q in ipairs(placed.patches) do over(q.x, q.y, q.r) end
		end
		for cell in pairs(cells) do
			for _, q in ipairs(qs) do add(cell, q) end
		end
		return out, things
	end

	-- objects: every one Harvest opened here, a fact of the cell (a gathering node by its kind)
	function ctx.objects()
		out = {}
		for id, maps in pairs(f.objects) do
			for cell, when in pairs(maps[map] or {}) do
				local info = objectOf(id)
				local line = (info and info.gather) or f.gathered[id]
				local q = { object = id, gather = line, why = "opened from this cell", answer = "opened from this cell",
					when = when ~= true and when or nil }
				if line then
					q.kind, q.key = "node", "node:" .. id .. ":" .. cell
					q.ask = ("whether it spawns here (a gathering node, %s)"):format(PROFESSION[line] or "skill line " .. line)
				else
					q.kind, q.key, q.ask = "object", "object:" .. id .. ":" .. cell, "whether it stands here"
				end
				add(cell, q)
			end
		end
		for _, l in pairs(out) do table.sort(l, T.Before) end
		return out
	end

	-- whether creature id's questions read a character's state (T.Touched's "chars"): a quest
	-- giver's, and a vendor's that sells only after a quest (who.flagged)
	function ctx.reads(id)
		local info = npcOf(id)
		return (info and (info.quest or info.after)) or f.quest[id] or false
	end
	return ctx
end

function T.Creature(ctx, id) return ctx.creature(id) end
function T.Objects(ctx) return ctx.objects() end

-- the creatures with a place on map: a life or a sighting there
function T.Creatures(f, map)
	local out = {}
	for id, ls in pairs(f.livesOf) do
		for _, l in ipairs(ls) do
			if l.map == map then out[id] = true break end
		end
	end
	for id, maps in pairs(f.sights) do
		if maps[map] then out[id] = true end
	end
	return out
end

function T.Map(f, map, m, known, who)
	local ctx = T.Context(f, map, m, known, who)
	local out = {}
	local function merge(cells)
		for cell, l in pairs(cells) do
			local into = out[cell] or {}
			out[cell] = into
			for _, q in ipairs(l) do into[#into + 1] = q end
		end
	end
	local things = {}
	for id in pairs(T.Creatures(f, map)) do
		local cells, ts = ctx.creature(id)
		merge(cells)
		for _, t in ipairs(ts) do things[#things + 1] = t end
	end
	merge(ctx.objects())
	for _, l in pairs(out) do table.sort(l, T.Before) end
	table.sort(things, function(a, b) return a.key < b.key end)
	return out, things
end

return T
