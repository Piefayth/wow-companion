-- Each cell's task list, the facts still missing about what is in it (TaskRules.lua has the
-- rules), for the window to show: a cell is complete only when every task on its list that
-- blocks is done, and complete claims no more than those tasks check.
--   C.CellTasks(map, cell) -> tasks, complete: tasks as TaskRules' T.Map gives them, the
--       ground's own first: { kind = "walk", done (every creature's nameplate seen from it),
--       blocks, why, finish, missing (G.Visit's lacks) }; nil off a gridded map
--   C.OpenCells(map) -> { [cell] = n }: the cells whose own tasks (not the ground's) hold n
--       open blocking ones, for the map's marks; nil off a gridded map
--   C.TaskCounts(map) -> { complete, total (cells with ground), swum, water (the same of the
--       cells of water with no ground, counted apart), open, done (blocking tasks), sources (Sources.State(): "ready" when a database's spawns are in them), journal
--       (whether the journal is read: C.Ready()) }; nil off a gridded map
-- A map's lists are made when first asked and again after a change of what Harvest knows
-- (any record changing a fact: T.Add) or of the database; a cell's and the counts are read
-- from them. The first ask starts the journal's read (C.Read) and the database's
-- (Sources.Read).
local C = HarvestChecklist
local G, T, S = C.Grid, C.TaskRules, C.Sources

local facts = T.Facts()
local version = 0 -- counts every change the lists depend on
local cache = {}  -- uiMapID -> { version, cells }

-- Harvest's points are thousandths of the map
local function cellOf(map, x, y)
	local m = C.Map(map)
	return m and G.Cell(m, x * m.w / 1000, y * m.h / 1000)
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
C.OnRecord(function(rec)
	if T.Add(facts, rec, cellOf) then changed() end
end)
S.OnReady(changed)
-- a quest handed in may open a vendor (T4: Sources.Npc's after)
local events = CreateFrame("Frame")
events:RegisterEvent("QUEST_TURNED_IN")
events:SetScript("OnEvent", changed)

-- the character, for T4
local SIDE = { Alliance = "A", Horde = "H" }
local function who()
	local _, class = UnitClass("player")
	return { faction = SIDE[UnitFactionGroup("player")], class = class,
		done = function(quest) return C_QuestLog.IsQuestFlaggedCompleted(quest) end }
end

local function lists(map)
	local m = C.Map(map)
	if not m then return nil end
	C.Read()
	S.Read()
	local c = cache[map]
	if c and c.version == version then return c.cells end
	local spawns = {}
	for _, s in ipairs(S.Spawns(map, m.w, m.h)) do
		local cell = G.Cell(m, s.x, s.y)
		if cell then spawns[#spawns + 1] = { kind = s.kind, id = s.id, cell = cell } end
	end
	local cells = T.Map(facts, map, spawns, { npc = S.Npc, object = S.Object }, who())
	cache[map] = { version = version, cells = cells }
	return cells
end

local LACKS = { { G.FRIENDLY, "friendly nameplates" }, { G.ENEMIES, "enemy nameplates" },
	{ G.FAR, "nameplates reaching all of it" } }
local LEVELS = ("its ground lies on levels more than %d yd apart and the path has no height, so which level's creatures got a plate is unknown"):format(G.RADIUS)
-- the ground's task: every creature's nameplate seen from the cell; nil for a cell that is no task
local function walk(map, cell)
	if C.Off(map)[cell] then return nil end
	local done, missing = C.Complete(map)[cell] == true, C.Visited(map)[cell]
	local high = C.Levels(map)[cell]
	local why = high and ("never walked; " .. LEVELS) or "never walked"
	if done then
		why = "walked with every creature's nameplate showing"
	elseif missing then
		local lacks = {}
		for _, l in ipairs(LACKS) do
			if missing % (2 * l[1]) >= l[1] then lacks[#lacks + 1] = l[2] end
		end
		why = #lacks > 0 and ("walked without " .. table.concat(lacks, " or ")) or "walked"
		if missing >= G.LEVELS then why = why .. "; " .. LEVELS end
	end
	if C.Swim(map)[cell] then why = "water, swum (counted apart from the ground): " .. why end
	return { kind = "walk", done = done, blocks = true, missing = missing, why = why,
		finish = high and "levels unknown: a path with no height cannot finish it"
			or ("walk it with friendly and enemy nameplates on, reaching %d yards"):format(G.RADIUS) }
end

function C.CellTasks(map, cell)
	local cells = lists(map)
	if not cells then return nil end
	local out = {}
	local ground = walk(map, cell)
	if ground then out[1] = ground end
	for _, t in ipairs(cells[cell] or {}) do out[#out + 1] = t end
	return out, T.Open(out) == 0
end

-- map's cells whose own lists (the ground's task aside) hold open blocking tasks:
-- { [cell] = how many }; nil off a gridded map
function C.OpenCells(map)
	local cells = lists(map)
	if not cells then return nil end
	local out = {}
	for cell, l in pairs(cells) do
		local open = T.Open(l)
		if open > 0 then out[cell] = open end
	end
	return out
end

function C.TaskCounts(map)
	local cells = lists(map)
	if not cells then return nil end
	local m = C.Map(map)
	local wet = C.Swim(map)
	local total, water, walked = m.cols * m.rows, 0, 0
	for _ in pairs(C.Off(map)) do total = total - 1 end
	for _ in pairs(wet) do water = water + 1 end
	local complete, swum, open, done = 0, 0, 0, 0
	for cell in pairs(C.Complete(map)) do
		walked = walked + 1
		if T.Open(cells[cell]) == 0 then
			if wet[cell] then swum = swum + 1 else complete = complete + 1 end
		end
	end
	for _, l in pairs(cells) do
		local o, d = T.Open(l)
		open, done = open + o, done + d
	end
	return { complete = complete, total = total - water, swum = swum, water = water, open = open + total - walked,
		done = done + walked, sources = S.State(), journal = C.Ready() }
end
