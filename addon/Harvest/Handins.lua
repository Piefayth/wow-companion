-- Quest hand-ins: one "handin" record as a quest's reward window offers its turn-in
-- (QUEST_COMPLETE): the quest, who takes it, the items its progress window asked for
-- (QUEST_PROGRESS, just before, for the same quest) and the currencies it gives
-- (a Merchant's Favor hand-in: the Sealed crate asked, the Favor given; no game table
-- holds either), and what the reward window offers (M20): its rewards and choices (items: n),
-- coin (copper), experience, the spells it teaches or casts (spells: C_QuestInfoSystem's
-- GetQuestRewardSpells, "id,id"; schema 17) and its skill points (skill: GetRewardSkillPoints'
-- third; nil when none). What it offers, whether or not the player then completes it.
-- Written once a window: QUEST_COMPLETE fires twice for one here (5 of 106 quests, both in one
-- second: the Fable audit's 5), so a quest's reward window, until QUEST_FINISHED closes it, is one
-- record, and the items asked are kept for it until then.
local H = Harvest

local function items(kind, count)
	if not count then return end
	local out = {}
	for i = 1, count do
		local _, _, n, _, _, item = GetQuestItemInfo(kind, i)
		n, item = H.Read("handin.count", n), H.Read("handin.item", item)
		if not n or not item then return end
		out[item] = (out[item] or 0) + n
	end
	return out
end

local handin
H.Hook("reset", "Handins", function() handin = nil end)

local function current()
	local quest = H.Read("handin.quest", GetQuestID())
	local src, id, guid = H.Source("questnpc", "handin")
	if not quest or not src then return end
	local w = handin
	if not w or w.quest ~= quest or w.guid ~= guid then
		w = { quest=quest, src=src, id=id, guid=guid }
		handin = w
	end
	return w
end

H.Events("Handins", {
	QUEST_PROGRESS = function()
		local w = current()
		if not w then return end
		w.items = items("required", H.Read("handin.asked", GetNumQuestItems())) or w.items
		w.pending = not w.items
	end,
	QUEST_COMPLETE = function()
		local w = current()
		if not w or w.pending or w.written then return end
		w.rewards = items("reward", H.Read("handin.rewards", GetNumQuestRewards())) or w.rewards
		w.choices = items("choice", H.Read("handin.choices", GetNumQuestChoices())) or w.choices
		if not w.rewards or not w.choices then return end
		local rows = H.Read("handin.currencies", C_QuestInfoSystem.GetQuestRewardCurrencies(w.quest))
		if not rows then return end
		local currencies = {}
		for _, c in ipairs(rows) do
			local id, n = H.Read("handin.currency", c.currencyID), H.Read("handin.amount", c.totalRewardAmount)
			if not id or not n then return end
			currencies[id] = (currencies[id] or 0) + n
		end
		local spells = {}
		for _, spell in ipairs(H.Read("handin.spells", C_QuestInfoSystem.GetQuestRewardSpells(w.quest)) or {}) do
			spell = H.Read("handin.spell", spell)
			if not spell then return end
			spells[#spells + 1] = spell
		end
		table.sort(spells)
		H.Write({ kind = "handin", quest = w.quest, src = w.src, id = w.id, items = w.items, currencies = currencies,
			rewards = w.rewards, choices = w.choices, coin = H.Read("handin.coin", GetRewardMoney()), xp = H.Read("handin.xp", GetRewardXP()),
			spells = #spells > 0 and table.concat(spells, ",") or nil,
			skill = H.Read("handin.skill", (select(3, GetRewardSkillPoints()))) })
		w.written = true
	end,
	QUEST_FINISHED = function() handin = nil end,
})
