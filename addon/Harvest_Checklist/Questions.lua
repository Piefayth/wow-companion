-- Each cell's questions, open and answered (QuestionRules.lua has the rules), for the window to
-- show. A cell is never finished: it has questions, and facts (walked or not, no ground,
-- unreachable, water). Walked is one thing everywhere: its ground's question answered, seen whole
-- (Checklist.lua's C.Whole).
--   C.CellQuestions(map, cell) -> questions as QuestionRules' T.Map gives them, the ground's
--       own among them (none on a cell that is no ground: Checklist.lua's C.Off): which
--       creatures stand here (answered by a walk with every nameplate, G.Visit; its lacks
--       when walked without), and on a cell of stacked levels what stands on the others
--       (answered once the path, with its heights, came within reach of every level:
--       Checklist.lua's C.Level). In T.Before's order, open first; nil off a
--       gridded map.
--   C.Things(map) -> { thing, ... }: what the map's questions are about, one a creature's place
--       (in every cell it overlaps) or an object Harvest saw in a cell, for the map's pins: { key,
--       cell (a creature's: the one its place's middle lies in), npc | object, x, y, r (a
--       creature's place: within r yards of x, y east and south of the map's top left, as T.Map's
--       questions say), questions (its, in T.Before's order), open (how many of them are) }, by key;
--       the ground's own questions are no thing's (the fog says them); nil off a gridded map
--   C.Counts(map) -> { walked (seen whole), total (cells with ground or water), sources
--       (Sources.State(): "ready" when the database's facts are in the questions) }; nil off a
--       gridded map
-- A map's lists are made when first asked and again after a change of what Harvest knows
-- (any record changing a fact: T.Add) or of the database; a cell's questions and the things
-- are read from them. The first ask starts the journal's read (C.Read) and the database's
-- (Sources.Read).
local C = HarvestChecklist
local G, T, S = C.Grid, C.QuestionRules, C.Sources

local facts = T.Facts()
local version = 0 -- counts every change the lists depend on
local cache = {}  -- uiMapID -> { version, cells, things (C.Things', once asked) }

-- Harvest's points are thousandths of the map (divided first: 1000 of them is then exactly the
-- map's edge, never a rounding past it)
local function cellOf(map, x, y)
	local m = C.Map(map)
	return m and G.Cell(m, x / 1000 * m.w, y / 1000 * m.h)
end

-- a change: the lists are made again when next asked, and the window told within half a second
local telling
local function changed()
	version = version + 1
	if telling then return end
	telling = true
	C_Timer.After(0.5, function()
		telling = false
		C.Changed()
	end)
end
C.OnRecord(function(rec, time, character, reach, scope)
	if T.Add(facts, rec, cellOf, time, character, reach, scope) then changed() end
end)
S.OnReady(changed)
-- a quest handed in may open a vendor (T4: Sources.Npc's after)
local events = CreateFrame("Frame")
events:RegisterEvent("QUEST_TURNED_IN")
events:SetScript("OnEvent", changed)

-- the character, for T4, and its quests as Harvest recorded them (its ID, and now)
local SIDE = { Alliance = "A", Horde = "H" }
local function who()
	local _, class = UnitClass("player")
	return { faction = SIDE[UnitFactionGroup("player")], class = class,
		flagged = function(quest) return C_QuestLog.IsQuestFlaggedCompleted(quest) end,
		character = HarvestCharacterDB and HarvestCharacterDB.id, now = GetServerTime() }
end

-- what the database says (Sources.lua), its quests only once they are read (without them every
-- quest would read as one it lacks); a quest's title, else the game's when it has it
local function title(quest) return C_QuestLog.GetTitleForQuestID(quest) end
local function known()
	local quests = S.State() == "ready"
	return { npc = S.Npc, object = S.Object, title = title,
		quest = quests and S.Quest or nil, starts = quests and S.Starts or nil, ends = quests and S.Ends or nil }
end

local function lists(map)
	local m = C.Map(map)
	if not m then return nil end
	C.Read()
	S.Read()
	local c = cache[map]
	if c and c.version == version then return c.cells end
	local k = known()
	k.spawns = function(id) return S.Spawns(id, map, m.w, m.h) end
	local cells = T.Map(facts, map, m, k, who())
	cache[map] = { version = version, cells = cells }
	return cells
end

local LACKS = { { G.FRIENDLY, "friendly nameplates" }, { G.ENEMIES, "enemy nameplates" },
	{ G.MINOR, "minor enemies' nameplates" }, { G.ALL, "nameplates always shown" }, { G.FAR, "nameplates reaching all of it" } }
-- the ground's own questions of a cell, none on one that is no ground
local function ground(map, cell)
	if C.Off(map)[cell] then return {} end
	local whole, missing, high = C.Whole(map)[cell], C.Visited(map)[cell], C.Level(map, cell)
	local q = { kind = "ground", key = "ground:" .. cell, ask = "which creatures stand here" }
	if whole then
		q.answer = high and not high.when and "seen with every nameplate, on the level walked" or "seen with every nameplate"
		q.when, q.why = whole, "walked with every nameplate on (friendly, enemy, minor, always shown) reaching all of it"
	else
		q.open = true
		q.how = ("a walk with friendly, enemy and minor enemies' nameplates on and always shown, reaching %d yards"):format(G.RADIUS)
		q.why = "never walked"
		if missing then
			local lacks = {}
			for _, l in ipairs(LACKS) do
				if missing % (2 * l[1]) >= l[1] then lacks[#lacks + 1] = l[2] end
			end
			q.why = "visited without " .. table.concat(lacks, " or ")
		end
	end
	local out = { q }
	if high then
		local l = { kind = "levels", key = "levels:" .. cell, ask = "what stands on its other levels" }
		if high.when then
			l.answer, l.when = "every level seen with every nameplate", high.when
			l.why = ("a walk with every nameplate on came within %d yd of each, its height read"):format(G.RADIUS)
		else
			l.open = true
			l.why = ("its ground lies on levels more than %d yd apart, and a nameplate's reach counts height"):format(G.RADIUS)
			l.how = high.total and ("a walk with every nameplate on within %d yd of each level, its height read (%d of %d places seen)")
				:format(G.RADIUS, high.total - high.left, high.total) or "nothing yet: the walking maps give no level's height, so its levels are unknown"
		end
		out[2] = l
	end
	return out
end

function C.CellQuestions(map, cell)
	local cells = lists(map)
	if not cells then return nil end
	local out = ground(map, cell)
	for _, q in ipairs(cells[cell] or {}) do out[#out + 1] = q end
	table.sort(out, T.Before)
	return out
end

function C.Things(map)
	local cells = lists(map)
	if not cells then return nil end
	local c = cache[map]
	if c.things then return c.things end
	local out, by = {}, {}
	for cell, l in pairs(cells) do
		for _, q in ipairs(l) do
			-- a creature's place is one thing in every cell it overlaps; an object one in each cell
			local key = q.npc and ("npc:%d:%s"):format(q.npc, q.place) or ("object:%d:%d"):format(q.object, cell)
			local t = by[key]
			if not t then
				t = { key = key, cell = q.home or cell, npc = q.npc, object = q.object, x = q.x, y = q.y, r = q.r, questions = {}, open = 0 }
				by[key], out[#out + 1] = t, t
			end
			if t.cell == cell then
				t.questions[#t.questions + 1] = q
				if q.open then t.open = t.open + 1 end
			end
		end
	end
	table.sort(out, function(a, b) return a.key < b.key end)
	c.things = out
	return out
end

function C.Counts(map)
	local m = C.Map(map)
	if not m then return nil end
	local total, walked = m.cols * m.rows, 0
	for _ in pairs(C.Off(map)) do total = total - 1 end
	for _ in pairs(C.Whole(map)) do walked = walked + 1 end
	return { walked = walked, total = total, sources = S.State() }
end
