-- The character's quests (the session header's `character` says whose):
-- - "log": the quest log, at each chunk's start and whenever it changes: per quest its ID,
--   its state (held; ready to hand in; failed) and its item objectives still open, as
--   objective numbers (a quest item drops only while its objective is open, so the pipeline
--   counts it over the corpses of that time; which item it asks for is in the quest's data).
-- - "done": the completed quests (C_QuestLog.GetAllCompletedQuestIDs) as what changed since
--   the journal last held this character's set (H.Held): the whole set the first time
--   (`base`), then the quests added and dropped. Read out of a fight at each chunk's start, a
--   second after a turn-in, and when the log's quests change. Units.lua writes each creature
--   once more after quests are added (a sighting per quest state, for phases). A quest leaving the log as it
--   enters the set was handed in; leaving without, abandoned; one entering with no log entry
--   and no window is a flag the server set by itself.
-- Measurement m20: whether the set holds each quest turned in (QUEST_TURNED_IN), against
-- IsQuestFlaggedCompleted for it at the same read.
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

local turned = {} -- quests turned in since the set was last read

local function done()
	local ids = C_QuestLog.GetAllCompletedQuestIDs()
	if type(ids) ~= "table" then
		H.Count("done.none")
		return
	end
	local now = {}
	for _, id in ipairs(ids) do
		id = H.Read("done.id", id)
		if not id then return end -- a set with a hidden ID would read as quests dropped
		now[id] = true
	end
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

-- each chunk's start: the log again (a chunk read alone has it) and the set, once the game
-- has said the log is loaded (its first QUEST_LOG_UPDATE of the UI session, which reads both)
local loaded
H.On(function(rec)
	if rec.kind ~= "session" or not loaded then return end
	last = nil
	log()
	calmDone()
end)

H.Events({
	QUEST_LOG_UPDATE = function()
		loaded = true
		log()
	end,
	QUEST_TURNED_IN = function(quest)
		quest = H.Read("done.turnin", quest)
		if quest then turned[quest] = true end
		C_Timer.After(1, calmDone)
	end,
})
