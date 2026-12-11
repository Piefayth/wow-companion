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

local asked   -- { quest, items } from the last progress window
local written -- the quest whose reward window is written, until the window closes

H.Events("Handins", {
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
		if not quest or written == quest then return end
		local currencies = {}
		for _, c in ipairs(C_QuestInfoSystem.GetQuestRewardCurrencies(quest) or {}) do
			local id, n = H.Read("handin.currency", c.currencyID), H.Read("handin.amount", c.totalRewardAmount)
			if not id or not n then return end
			currencies[id] = (currencies[id] or 0) + n
		end
		local function offered(kind, count)
			local out = {}
			for i = 1, count or 0 do
				local _, _, n, _, _, item = GetQuestItemInfo(kind, i)
				n, item = H.Read("handin.reward.count", n), H.Read("handin.reward.item", item)
				if not n or not item then return nil end
				out[item] = (out[item] or 0) + n
			end
			return out
		end
		local spells = {}
		for _, spell in ipairs(C_QuestInfoSystem.GetQuestRewardSpells(quest) or {}) do
			spell = H.Read("handin.spell", spell)
			if not spell then
				spells = nil
				break
			end
			spells[#spells + 1] = spell
		end
		if spells then table.sort(spells) end
		local src, id = H.Parse(H.Read("handin.guid", UnitGUID("questnpc")))
		H.Write({ kind = "handin", quest = quest, src = src, id = id,
			items = asked and asked.quest == quest and asked.items or nil, currencies = currencies,
			rewards = offered("reward", H.Read("handin.rewards", GetNumQuestRewards())),
			choices = offered("choice", H.Read("handin.choices", GetNumQuestChoices())),
			coin = H.Read("handin.coin", GetRewardMoney()), xp = H.Read("handin.xp", GetRewardXP()),
			spells = spells and #spells > 0 and table.concat(spells, ",") or nil,
			skill = H.Read("handin.skill", (select(3, GetRewardSkillPoints()))) })
		written = quest
	end,
	QUEST_FINISHED = function() asked, written = nil, nil end,
})
