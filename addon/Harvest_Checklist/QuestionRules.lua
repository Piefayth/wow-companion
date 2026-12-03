-- The open questions about what stands in a cell, with no game calls (property-tested: python
-- -I tools/test_checklist.py; player/research/data-harvest/plan.md 6.1). A question is a thing a
-- record of Harvest's could fill in; it stays open until one does, and once answered it stays
-- listed as a fact. Nothing is ranked or weighed, and a cell is never finished: a cell has
-- questions, open or answered, and nothing else. What stands there is only what Harvest saw
-- there: a database never puts a thing in a cell (its spawns are claims about a world that
-- changes by season, quest state and phase; the player, 2026-12-03), it only says more of a
-- thing seen (Sources.lua: its roles, the quests it gives and takes, their conditions, and the
-- one spawn point where a creature seen by its nameplate can stand). The
-- answers come from Harvest's records alone, folded in one at a time (T.Add). A giver's
-- questions follow the character's quest state as Harvest recorded it (T.State, T.Possible:
-- docs/proposals/checklist-quest-states.md 5). The ground's own questions (which creatures
-- stand here, what stands on its other levels) are Questions.lua's and join these there.
local T = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.QuestionRules = T

-- T1: the resolved corpses a creature's drops are known from (plan.md; the player's number to set)
T.TRIALS = 100
-- CheckInteractDistance's indexes 1 to 4 (Harvest's unit `near` bits), in yards: the larger of
-- what retail (28, 8, 7, 28) and Classic (28, 11.11, 9.9, 28) give, unmeasured on Forever, so a
-- unit within one stood no further off (a bound too wide only places less)
T.NEAR = { 28, 11.11, 9.9, 28 }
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
		at = {},       -- npc -> map -> { [cell] = { x, y } }: where its window first opened there (the player beside
		               -- it) or its vignette stood, thousandths of the map
		seen = {},     -- npc -> map -> { [cell] = true }: where the player stood when sighting it
		plates = {},   -- npc -> map -> { [cell] = { { x, y, reach }, ... } }: where the player stood (thousandths of
		               -- the map) when it was seen within a known distance (its nameplate's reach then, or an
		               -- interaction distance: T.NEAR), and that distance (yards): it stood within it
		killed = {},   -- npc -> map -> { [cell] = true }: where the player stood at a kill of it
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

-- Fold one of Harvest's records (Model.lua's shape, as Harvest.On hands it over or
-- Records.lua reads it back) into facts f: cellOf(map, x, y) is the cell holding a point (nil
-- off a gridded map), time the server's when it was written, who the character its session
-- header names, reach the nameplates' distance then (yards; its header's nameplateMaxDistance).
-- True when anything the rules read changed.
function T.Add(f, rec, cellOf, time, who, reach)
	local kind = rec.kind
	local function cell(x, y) return rec.map and x and cellOf(rec.map, x, y) end
	local function place() return { x = rec.x, y = rec.y } end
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
		local a = mark(f.seen, rec.npc, rec.map, cell(rec.x, rec.y))
		local b = (rec.reaction or 0) >= FRIENDLY and set(f.friendly, rec.npc, true)
		local c = rec.attack and set(f.attackable, rec.npc, true)
		local here = cell(rec.x, rec.y)
		-- the yards it stood within: the plates' reach for a nameplate; an interaction distance it
		-- was within, any way seen, when that is less (T.NEAR)
		local within = rec.via == "plate" and reach and reach > 0 and reach or nil
		for i, yards in ipairs(T.NEAR) do
			if rec.near and rec.near % (2 ^ i) >= 2 ^ (i - 1) and yards < (within or math.huge) then within = yards end
		end
		if here and within then
			local maps = f.plates[rec.npc] or {}
			f.plates[rec.npc] = maps
			local cells = maps[rec.map] or {}
			maps[rec.map] = cells
			local l = cells[here] or {}
			cells[here] = l
			l[#l + 1] = { x = rec.x, y = rec.y, reach = within }
			c = true
		end
		return a or b or c
	elseif kind == "dialog" then
		if rec.src == "object" then return mark(f.objects, rec.id, rec.map, cell(rec.x, rec.y), time) end
		if rec.src ~= "npc" then return false end
		local a = mark(f.at, rec.id, rec.map, cell(rec.x, rec.y), place())
		local b = not f.opened[rec.id] and set(f.opened, rec.id, time)
		local c = rec.what == "quest" and set(f.quest, rec.id, true)
		return a or b or c or false
	elseif kind == "vendor" or kind == "trainer" then
		local a = mark(f.at, rec.npc, rec.map, cell(rec.x, rec.y), place())
		local b = not f.opened[rec.npc] and set(f.opened, rec.npc, time)
		local whole = rec.hid == nil and (kind == "vendor" or rec.filtered == false)
		local c = list(f[kind], rec.npc, whole, #(rec.rows or {}), time)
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
		l[#l + 1] = { time = time, character = who, whole = rec.window ~= "detail" and rec.hid == nil, rows = rows }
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
		local a = mark(f.objects, rec.id, rec.map, cell(rec.x, rec.y), time)
		local line = GATHER[rec.window]
		return line and set(f.gathered, rec.id, line) or a
	elseif kind == "vignette" then
		if rec.src == "object" then return mark(f.objects, rec.id, rec.map, cell(rec.x, rec.y), time) end
		return rec.src == "npc" and mark(f.at, rec.id, rec.map, cell(rec.x, rec.y), place()) or false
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
	window = 9, object = 10, node = 11, drops = 12 }
function T.Before(a, b)
	if (a.open == true) ~= (b.open == true) then return a.open == true end
	if a.kind ~= b.kind then return T.ORDER[a.kind] < T.ORDER[b.kind] end
	local x, y = a.npc or a.object or 0, b.npc or b.object or 0
	if x ~= y then return x < y end
	return a.key < b.key
end

local function count(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

local function cellsOf(t, id, map)
	return t[id] and t[id][map]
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
-- same key), npc | object, x and y (where the creature stands, yards east and south of the map's
-- top left: whose window opened in the cell, where the player stood as it first did; else, its
-- one spawn point consistent with its nameplates seen from the cell (within each one's reach of
-- where the player stood), the creature then listed in the cell holding that point; none when
-- no spawn or several are: the observation cannot choose, plan.md 7), ask (the question, in words), why
-- (where it comes from), open (true while no record answers it), how (open: the record that
-- would), answer and when (answered: what the record said, and the server's time it was
-- written, when known), have and want (drops: resolved corpses), gather (node: its skill line),
-- visits (offers: the giver's lists read, see giver below) }.
function T.Map(f, map, m, known, who)
	local out = {}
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

	-- creature id in cell, at: where it stands (yards), nil when unknown
	local function npc(cell, id, at)
		local info = npcOf(id)
		local function ask(q)
			q.npc = id
			if at then q.x, q.y = at.x, at.y end
			add(cell, q)
		end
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
	end

	-- the one spawn of creature id that its nameplates seen from a cell allow: within some
	-- sighting's reach of where the player stood (each sighting is of one of those spawns, so a
	-- single one is where it stands); nil when none or several are, or none was seen by its plate
	local spawnsOf = known and known.spawns or none
	local function only(id, sights)
		local found
		for _, s in ipairs(sights and spawnsOf(id) or {}) do
			for _, p in ipairs(sights) do
				local dx, dy = s.x - p.x / 1000 * m.w, s.y - p.y / 1000 * m.h
				if dx * dx + dy * dy <= p.reach * p.reach then
					if found and found ~= s then return nil end
					found = s
					break
				end
			end
		end
		return found
	end
	-- creatures: where Harvest opened them, else on their one spawn the nameplates seen allow, else
	-- in each cell Harvest saw or killed them from
	local G = HarvestChecklist.Grid
	local harvested = {}
	for _, t in ipairs({ f.at, f.seen, f.killed }) do
		for id, maps in pairs(t) do
			if maps[map] then harvested[id] = true end
		end
	end
	for id in pairs(harvested) do
		local at = cellsOf(f.at, id, map)
		if at then
			for cell, p in pairs(at) do npc(cell, id, { x = p.x / 1000 * m.w, y = p.y / 1000 * m.h }) end
		else
			local from, plates = {}, cellsOf(f.plates, id, map) or {}
			for cell in pairs(cellsOf(f.seen, id, map) or {}) do from[cell] = true end
			for cell in pairs(cellsOf(f.killed, id, map) or {}) do from[cell] = true end
			-- cell -> { [spawn] = true }: the spawns it was placed on in that cell (none: nowhere known)
			local spots = {}
			for cell in pairs(from) do
				local s = only(id, plates[cell])
				local c = s and G.Cell(m, s.x, s.y) or cell
				spots[c] = spots[c] or {}
				if s then spots[c][s] = true end
			end
			for cell, set in pairs(spots) do
				local s = next(set)
				npc(cell, id, s and next(set, s) == nil and s or nil) -- two spawns in one cell: neither said
			end
		end
	end

	-- objects: every one Harvest opened here, a fact of the cell (a gathering node by its kind)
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

return T
