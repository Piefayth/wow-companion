-- The item objectives open in the quest log, as "quest.objective" numbers: a quest
-- item drops only while its objective is open, so the pipeline counts it over the
-- corpses of that time. Written when the set changes, and in every session header.
-- The game names the item only in the objective's text, which is never read here:
-- which item an objective asks for is in the quest's own data.
local H = Harvest

function H.OpenObjectives()
	local open = {}
	for i = 1, C_QuestLog.GetNumQuestLogEntries() or 0 do
		local q = C_QuestLog.GetInfo(i)
		local quest = q and not q.isHeader and H.Read("quest.id", q.questID)
		for index, o in ipairs(quest and C_QuestLog.GetQuestObjectives(quest) or {}) do
			if H.Read("quest.type", o.type) == "item" and H.Read("quest.finished", o.finished) == false then
				open[#open + 1] = quest .. "." .. index
			end
		end
	end
	table.sort(open)
	return #open > 0 and table.concat(open, ",") or nil
end

local last
H.Events({
	QUEST_LOG_UPDATE = function()
		local open = H.OpenObjectives()
		if open == last then return end
		last = open
		H.Write({ kind = "quest", open = open })
	end,
})
