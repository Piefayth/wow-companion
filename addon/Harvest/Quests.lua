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
-- - "progress": each tick of an objective (M19): the quest, the objective's number, how many it
--   has and needs, and where the player stood, at each QUEST_LOG_UPDATE that finds it higher
--   than the last read this session (the first read only notes them). From a loading screen on
--   (PLAYER_LEAVING_WORLD or LOADING_SCREEN_ENABLED, whichever comes first) the game answers stale,
--   lower counts until it has rebuilt its quest data (Questie's QuestLogCache, the Fable audit's
--   6): a read of a quest then that finds any count lower than the last, or no objectives where
--   there were some, is not taken, and its counts stay as they were until a read finds none
--   lower; outside a loading screen a lower count is the game's word (an item sold or used) and
--   is taken. It names no kill or
--   loot: the game ties none to it, and a tick can come before the kill's event (Polestar holds
--   one 3 s for that), so it is written unpaired; event and exploration objectives' places are
--   where they completed.
-- - "turnin": a quest handed in (QUEST_TURNED_IN), with the experience and copper it gave: a
--   repeatable that never enters the completed set is told from a reward window closed by it
--   (such quests fire only QUEST_TURNED_IN and QUEST_LOG_UPDATE, Questie found: the Fable audit's 15).
-- - "refuse": the game refused an accept or turn-in with a quest window open (M21): the quest
--   and the error's name (UI_ERROR_MESSAGE's type through GetGameMessageInfo, ERR_QUEST_*).
-- - "questmap": the quests the server marks on a map (C_QuestLog.GetQuestsOnMap: turn-ins and
--   objectives' areas, M23). These are hints, even for turn-ins. Record each place and type once per change in a
--   session, read out of a fight when the player's map changes (H.MapChanged) or the log does.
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
	-- an empty set where the journal holds quests is a read before the game has the set (at a
	-- logout, Questie found: the Fable audit's 10), never every quest dropped: no quest leaves the
	-- whole set at once (a repeatable's reset drops its own)
	if next(now) == nil and held.done and next(held.done) then return H.Count("done.empty") end
	local rec = M.Done(held.done, now)
	if rec and H.Write(rec) then held.done = now end
end
local calmDone = H.Calm(done)

local fulfilled  -- quest -> { [objective] = numFulfilled } at the last read this session
local recovering = {} -- quest -> true: held at a loading screen, its counts not taken until none reads lower
local function stale(old, objectives, now)
	if not old then return false end
	if #objectives == 0 and next(old) then return true end
	for index, have in pairs(now) do
		if old[index] and have < old[index] then return true end
	end
	return false
end
local function ticks()
	local first = not fulfilled
	local now = {}
	local map, x, y
	for i = 1, C_QuestLog.GetNumQuestLogEntries() or 0 do
		local q = C_QuestLog.GetInfo(i)
		local quest = q and not q.isHeader and H.Read("progress.id", q.questID)
		if quest then
			local objectives, counts, needs = C_QuestLog.GetQuestObjectives(quest) or {}, {}, {}
			for index, o in ipairs(objectives) do
				local have = H.Read("progress.have", o.numFulfilled)
				if have then counts[index], needs[index] = have, H.Read("progress.need", o.numRequired) end
			end
			local old = not first and fulfilled[quest]
			if recovering[quest] and stale(old, objectives, counts) then
				H.Count("progress.stale")
				now[quest] = old
			else
				recovering[quest] = nil
				now[quest] = counts
				for index, have in pairs(counts) do
					local was = old and old[index]
					if was and have > was then
						if not map then map, x, y = H.Place() end
						H.Write({ kind = "progress", quest = quest, objective = index, have = have, need = needs[index], map = map, x = x, y = y })
					end
				end
			end
		end
	end
	fulfilled = now
end
-- a loading screen begins: every quest held until its counts recover
local function loading()
	recovering = {}
	for quest in pairs(fulfilled or {}) do recovering[quest] = true end
end

-- the quests on the player's map, each change of its list
local function questmap()
	local map = H.Read("questmap.map", C_Map.GetBestMapForUnit("player"))
	if not map then return end
	local rows = {}
	for _, q in ipairs(C_QuestLog.GetQuestsOnMap(map) or {}) do
		local quest = H.Read("questmap.quest", q.questID)
		local x, y = H.Point("questmap", q)
		if quest and x then rows[#rows + 1] = { quest = quest, x = x, y = y, type = H.Read("questmap.type", q.type) } end
	end
	table.sort(rows, function(a, b) return a.quest < b.quest or a.quest == b.quest and (a.x < b.x or a.x == b.x and a.y < b.y) end)
	local rec = { kind = "questmap", map = map, rows = rows }
	if H.Changed("questmap:" .. map, rec) then H.Write(rec) end
end
local calmQuestmap = H.Calm(questmap)
H.MapChanged("Quests", function() if loaded then calmQuestmap() end end)

-- a quest window is open, and which quest it shows (QUEST_DETAIL, QUEST_PROGRESS, QUEST_COMPLETE)
local window
local function shows() window = H.Read("refuse.quest", GetQuestID()) end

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
H.On("Quests", function(rec)
	if rec.kind ~= "session" then return end
	last = nil
	log()
	calmDone()
end)

H.Events("Quests", {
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
		ticks()
		calmQuestmap()
	end,
	ZONE_CHANGED_NEW_AREA = function() if loaded then calmQuestmap() end end,
	PLAYER_LEAVING_WORLD = loading,
	LOADING_SCREEN_ENABLED = loading,
	QUEST_DETAIL = shows,
	QUEST_PROGRESS = shows,
	QUEST_COMPLETE = shows,
	QUEST_FINISHED = function() window = nil end,
	UI_ERROR_MESSAGE = function(kind)
		if not window then return end
		local name = GetGameMessageInfo(H.Read("refuse.type", kind) or -1)
		name = H.Read("refuse.name", name)
		if name and name:find("^ERR_QUEST") then H.Write({ kind = "refuse", quest = window, error = name }) end
	end,
	QUEST_TURNED_IN = function(quest, xp, coin)
		quest = H.Read("done.turnin", quest)
		if quest then
			turned[quest] = true
			H.Write({ kind = "turnin", quest = quest, xp = H.Read("turnin.xp", xp), coin = H.Read("turnin.coin", coin) })
		end
		C_Timer.After(1, calmDone)
	end,
})
