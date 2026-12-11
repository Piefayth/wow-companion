-- What a quest giver offers: one "offer" record of the quests a window of it shows, whenever
-- that list changes in a session (per giver and kind of window). Read as Blizzard's own
-- windows read them: the gossip window (GOSSIP_SHOW, and QUEST_LOG_UPDATE while it is open,
-- as GossipFrame updates: C_GossipInfo.GetAvailableQuests, GetActiveQuests), the quest
-- greeting (QUEST_GREETING: GetAvailableQuestInfo's questID, GetActiveQuestID), a quest's
-- detail window (QUEST_DETAIL: GetQuestID, the one quest it shows), and the windows of the
-- player's own quest at it, progress (QUEST_PROGRESS: "ready" when IsQuestCompletable) and
-- reward (QUEST_COMPLETE: "ready"), which the game opens with no greeting when that quest is
-- all the giver has for them (2026-12-04: of 106 givers, 31 known only by hand-ins). Per quest its ID and
-- whether it is offered, the player's ("active"), or the player's and complete ("ready", from
-- schema 7: the gossip row's isComplete, GetActiveTitle's second value); a quest whose ID the game
-- hid is left out and counted (hid). An offered quest's row also says, where the gossip or greeting
-- window gives it, whether it is trivial (grey) to the player, its frequency (Enum.QuestFrequency)
-- and whether it repeats (schema 17). What this character is offered then, not all the giver
-- has: quests done, or out of reach, are not in it.
local H = Harvest

local function write(window, unit, rows, hid)
	local src, id = H.Parse(H.Read("offer.guid", UnitGUID(unit)))
	if not src then return end
	table.sort(rows, function(a, b)
		if a.state ~= b.state then return a.state < b.state end
		return a.quest < b.quest
	end)
	local rec = { kind = "offer", src = src, id = id, window = window, hid = hid > 0 and hid or nil, rows = rows }
	if H.Changed("offer" .. src .. id .. window, rec) then H.Write(rec) end
end

-- a quest's row: 0 when it was read, 1 when the game hid it; trivial, frequency and repeatable as
-- the window gives them beside an offered quest (gossip and greeting only)
local function add(rows, quest, state, trivial, frequency, repeatable)
	quest = H.Read("offer.quest", quest)
	if not quest then return 1 end
	rows[#rows + 1] = { quest = quest, state = state, trivial = H.Read("offer.trivial", trivial),
		frequency = H.Read("offer.frequency", frequency), repeatable = H.Read("offer.repeatable", repeatable) }
	return 0
end

local gossiping -- the gossip window is open
local function gossip()
	local rows, hid = {}, 0
	for _, q in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do
		hid = hid + add(rows, q.questID, "offer", q.isTrivial, q.frequency, q.repeatable)
	end
	for _, q in ipairs(C_GossipInfo.GetActiveQuests() or {}) do
		hid = hid + add(rows, q.questID, H.Read("offer.complete", q.isComplete) and "ready" or "active")
	end
	write("gossip", "npc", rows, hid)
end

H.Events("Offers", {
	GOSSIP_SHOW = function()
		gossiping = true
		gossip()
	end,
	GOSSIP_CLOSED = function() gossiping = false end,
	QUEST_LOG_UPDATE = function()
		if gossiping then gossip() end
	end,
	QUEST_GREETING = function()
		local active = H.Read("offer.actives", GetNumActiveQuests())
		local available = H.Read("offer.availables", GetNumAvailableQuests())
		if not (active and available) then return end
		local rows, hid = {}, 0
		for i = 1, active do
			hid = hid + add(rows, GetActiveQuestID(i), H.Read("offer.complete", (select(2, GetActiveTitle(i)))) and "ready" or "active")
		end
		for i = 1, available do
			local trivial, frequency, repeatable, _, quest = GetAvailableQuestInfo(i)
			hid = hid + add(rows, quest, "offer", trivial, frequency, repeatable)
		end
		write("greeting", "questnpc", rows, hid)
	end,
	QUEST_DETAIL = function()
		local rows = {}
		write("detail", "questnpc", rows, add(rows, GetQuestID(), "offer"))
	end,
	-- the giver's window of the player's own quest: what it shows of the giver, as the detail
	-- window does (the game opens it straight away when that quest is all it has for them)
	QUEST_PROGRESS = function()
		local rows = {}
		write("progress", "questnpc", rows, add(rows, GetQuestID(), H.Read("offer.complete", IsQuestCompletable()) and "ready" or "active"))
	end,
	QUEST_COMPLETE = function()
		local rows = {}
		write("reward", "questnpc", rows, add(rows, GetQuestID(), "ready"))
	end,
})
