-- What a quest giver offers: one "offer" record of the quests a window of it shows, whenever
-- that list changes in a session (per giver and kind of window). Read as Blizzard's own
-- windows read them: the gossip window (GOSSIP_SHOW, and QUEST_LOG_UPDATE while it is open,
-- as GossipFrame updates: C_GossipInfo.GetAvailableQuests, GetActiveQuests), the quest
-- greeting (QUEST_GREETING: GetAvailableQuestInfo's questID, GetActiveQuestID) and a quest's
-- detail window (QUEST_DETAIL: GetQuestID, the one quest it shows). Per quest its ID and
-- whether it is offered, the player's ("active"), or the player's and complete ("ready", from
-- schema 7: the gossip row's isComplete, GetActiveTitle's second value); a quest whose ID the game
-- hid is left out and counted (hid). What this character is offered then, not all the giver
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

-- a quest's row: 0 when it was read, 1 when the game hid it
local function add(rows, quest, state)
	quest = H.Read("offer.quest", quest)
	if not quest then return 1 end
	rows[#rows + 1] = { quest = quest, state = state }
	return 0
end

local gossiping -- the gossip window is open
local function gossip()
	local rows, hid = {}, 0
	for _, q in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do hid = hid + add(rows, q.questID, "offer") end
	for _, q in ipairs(C_GossipInfo.GetActiveQuests() or {}) do
		hid = hid + add(rows, q.questID, H.Read("offer.complete", q.isComplete) and "ready" or "active")
	end
	write("gossip", "npc", rows, hid)
end

H.Events({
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
		for i = 1, available do hid = hid + add(rows, (select(5, GetAvailableQuestInfo(i))), "offer") end
		write("greeting", "questnpc", rows, hid)
	end,
	QUEST_DETAIL = function()
		local rows = {}
		write("detail", "questnpc", rows, add(rows, GetQuestID(), "offer"))
	end,
})
