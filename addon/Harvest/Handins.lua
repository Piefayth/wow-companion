-- Quest hand-ins: one "handin" record as a quest's reward window offers its turn-in
-- (QUEST_COMPLETE): the quest, who takes it, the items its progress window asked for
-- (QUEST_PROGRESS, just before, for the same quest) and the currencies it gives
-- (a Merchant's Favor hand-in: the Sealed crate asked, the Favor given; no game table
-- holds either). What it offers, whether or not the player then completes it.
local H = Harvest

local asked -- { quest, items } from the last progress window

H.Events({
	QUEST_PROGRESS = function()
		local quest = H.Read("handin.quest", GetQuestID())
		local items = {}
		for i = 1, H.Read("handin.asked", GetNumQuestItems()) or 0 do
			local _, _, n, _, _, item = GetQuestItemInfo("required", i)
			n, item = H.Read("handin.count", n), H.Read("handin.item", item)
			if not n or not item then
				asked = nil
				return
			end
			items[item] = (items[item] or 0) + n
		end
		asked = quest and { quest = quest, items = items }
	end,
	QUEST_COMPLETE = function()
		local quest = H.Read("handin.quest", GetQuestID())
		if not quest then return end
		local currencies = {}
		for _, c in ipairs(C_QuestInfoSystem.GetQuestRewardCurrencies(quest) or {}) do
			local id, n = H.Read("handin.currency", c.currencyID), H.Read("handin.amount", c.totalRewardAmount)
			if not id or not n then return end
			currencies[id] = (currencies[id] or 0) + n
		end
		local src, id = H.Parse(H.Read("handin.guid", UnitGUID("questnpc")))
		H.Write({ kind = "handin", quest = quest, src = src, id = id,
			items = asked and asked.quest == quest and asked.items or nil, currencies = currencies })
		asked = nil
	end,
})
