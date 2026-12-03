-- The character's quests (the session header's `character` says whose):
-- - "log": the quest log, at each chunk's start and whenever it changes: per quest its ID,
--   its state (held; ready to hand in; failed) and its item objectives still open, as
--   objective numbers (a quest item drops only while its objective is open, so the pipeline
--   counts it over the corpses of that time; which item it asks for is in the quest's data).
-- - "done": the completed quests (C_QuestLog.GetAllCompletedQuestIDs) as what changed since
--   the journal last held this character's set (H.Held): the whole set the first time
--   (`base`), then the quests added and dropped. Read out of a fight at each chunk's start, a
--   second after a turn-in, and when the log's quests change. Units.lua writes each creature
--   once more after quests are added (a sighting per quest state, for phases). A quest
--   leaving the log as it enters the set was handed in; leaving without, abandoned; one
--   entering with no log entry and no window is a flag the server set by itself.
-- Neither is read before the game has loaded the quests: no event says the completed set is
-- loaded (none among the documented ones), and Blizzard reads completion only after
-- PLAYER_ENTERING_WORLD (its new-player tutorial, at SETTINGS_LOADED) and in QUEST_LOG_UPDATE
-- (its tutorials' quest manager). So both wait for the first QUEST_LOG_UPDATE after
-- PLAYER_ENTERING_WORLD in each UI session. A set read early would write every quest
-- dropped, then added with the wrong time; `harvest.py measure` counts drops of quests that
-- are not repeatable, which only such a read makes.
-- Measurement m20: whether the set holds each quest turned in (QUEST_TURNED_IN), against
-- IsQuestFlaggedCompleted for it at the same read. m25: at each login, whether the set read at
-- PLAYER_ENTERING_WORLD was smaller than at that first QUEST_LOG_UPDATE (whether the wait is
-- needed).
local H = Harvest
local M = H.Model

-- the state of a quest in the log, nil when the game hid it
local function state(quest)
	local failed = H.Read("log.failed", C_QuestLog.IsFailed(quest))
	local ready = H.Read("log.ready", C_QuestLog.ReadyForTurnIn(quest))
	if failed then return "failed" end
	if ready then return "ready" end
	if failed == false and ready == false then return "held" end
end

local function read()
	local rows = {}
	for i = 1, C_QuestLog.GetNumQuestLogEntries() or 0 do
		local q = C_QuestLog.GetInfo(i)
		local quest = q and not q.isHeader and H.Read("log.id", q.questID)
		if quest then
			local open = {}
			for index, o in ipairs(C_QuestLog.GetQuestObjectives(quest) or {}) do
				if H.Read("log.type", o.type) == "item" and H.Read("log.finished", o.finished) == false then open[#open + 1] = index end
			end
			rows[#rows + 1] = { quest = quest, state = state(quest), objectives = #open > 0 and table.concat(open, "+") or nil }
		end
	end
	table.sort(rows, function(a, b) return a.quest < b.quest end)
	return rows
end

-- the completed set as { [quest] = true }, nil when the game gave none or hid an ID (a set
-- missing one would read as that quest dropped)
local function completed()
	local ids = C_QuestLog.GetAllCompletedQuestIDs()
	if type(ids) ~= "table" then
		H.Count("done.none")
		return nil
	end
	local now = {}
	for _, id in ipairs(ids) do
		id = H.Read("done.id", id)
		if not id then return nil end
		now[id] = true
	end
	return now
end

local entered, loaded -- PLAYER_ENTERING_WORLD, and a QUEST_LOG_UPDATE after it, this UI session
local atWorld          -- m25: how many the set held at PLAYER_ENTERING_WORLD of a login
local turned = {}      -- quests turned in since the set was last read

local function done()
	if not loaded then return end
	local now = completed()
	if not now then return end
	for quest in pairs(turned) do
		H.Count("m20.turnin")
		if now[quest] then H.Count("m20.set") end
		if C_QuestLog.IsQuestFlaggedCompleted(quest) then H.Count("m20.flag") end
	end
	turned = {}
	local held = H.Held()
	local rec = M.Done(held.done, now)
	if rec and H.Write(rec) then held.done = now end
end
local calmDone = H.Calm(done)

local last, quests -- the last log record's line, and its quests
local function log()
	if not loaded then return end
	local rows = read()
	local line = M.Line({ kind = "log", rows = rows }, 0)
	if line == last then return end
	last = line
	H.Write({ kind = "log", rows = rows })
	local ids = {}
	for i, row in ipairs(rows) do ids[i] = row.quest end
	ids = table.concat(ids, ",")
	if ids ~= quests then
		quests = ids
		calmDone()
	end
end

-- each chunk's start: the log again (a chunk read alone has it) and the set
H.On(function(rec)
	if rec.kind ~= "session" then return end
	last = nil
	log()
	calmDone()
end)

H.Events({
	PLAYER_ENTERING_WORLD = function(login)
		entered = true
		if login and not InCombatLockdown() then
			local now = completed()
			if now then
				atWorld = 0
				for _ in pairs(now) do atWorld = atWorld + 1 end
			end
		end
	end,
	QUEST_LOG_UPDATE = function()
		if not entered then return end
		if not loaded and atWorld and not InCombatLockdown() then
			local now = completed()
			if now then
				local n = 0
				for _ in pairs(now) do n = n + 1 end
				H.Count("m25.logins")
				if n > atWorld then H.Count("m25.grew") end
			end
		end
		loaded = true
		log()
	end,
	QUEST_TURNED_IN = function(quest)
		quest = H.Read("done.turnin", quest)
		if quest then turned[quest] = true end
		C_Timer.After(1, calmDone)
	end,
})
