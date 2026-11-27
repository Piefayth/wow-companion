-- The Merchant's Favor a hand-in gives (2026-11-26: no game data holds it, and plans ran
-- on the beta fan sites' numbers), kept as WowCompanionAgentDB.favorLog[sealedID] =
-- { per = Favor each, n = crates, at = time() }, the newest kept; tools/plan.py reads it.
-- Read from the hand-in window as it offers the turn-in (the Sealed crate it asks for, the
-- Favor it rewards), and measured at a hand-in: the crate leaving the bags and Favor rising
-- within a few seconds of each other. Only reads.
local M = WC.Module('FavorLog', { combat = 'wait' })

local FAVOR, FIRST, LAST, WINDOW = 3402, 248765, 248779, 5
local counts, drops, gains = {}, {}, {}

local function count()
	local now = {}
	for id = FIRST, LAST do now[id] = C_Item.GetItemCount(id, true) end
	return now
end

local function match()
	local t = GetTime()
	for i = #gains, 1, -1 do if t - gains[i].t > WINDOW then table.remove(gains, i) end end
	for i = #drops, 1, -1 do if t - drops[i].t > WINDOW then table.remove(drops, i) end end
	if #gains == 0 or #drops ~= 1 then return end -- one kind of crate at a time, or nothing is known
	local favor = 0
	for _, g in ipairs(gains) do favor = favor + g.n end
	local d = drops[1]
	save(d.id, favor / d.n, d.n)
	gains, drops = {}, {}
end

local function save(id, per, n)
	WowCompanionAgentDB.favorLog = WowCompanionAgentDB.favorLog or {}
	WowCompanionAgentDB.favorLog[id] = { per = per, n = n, at = time() }
end

-- the quest window: the Sealed crate it asks for (progress), the Favor it gives (complete)
local asked
local function offered()
	for i = 1, GetNumQuestItems() do
		local id = tonumber((GetQuestItemLink('required', i) or ''):match('item:(%d+)'))
		local _, _, n = GetQuestItemInfo('required', i)
		if id and id >= FIRST and id <= LAST then asked = { id = id, n = n or 1, quest = GetQuestID() } end
	end
	for _, c in ipairs(C_QuestInfoSystem.GetQuestRewardCurrencies(GetQuestID()) or {}) do
		if c.currencyID == FAVOR and asked and asked.quest == GetQuestID() then
			save(asked.id, c.totalRewardAmount / asked.n, asked.n)
		end
	end
end

function M:Enable()
	M:Event('QUEST_PROGRESS', function() pcall(offered) end)
	M:Event('QUEST_COMPLETE', function() pcall(offered) end)
	counts = count()
	M:Event('BAG_UPDATE_DELAYED', function()
		local now = count()
		for id, n in pairs(now) do
			if n < (counts[id] or 0) then drops[#drops + 1] = { id = id, n = counts[id] - n, t = GetTime() } end
		end
		counts = now
		match()
	end)
	M:Event('CURRENCY_DISPLAY_UPDATE', function(_, currency, _, change)
		if currency == FAVOR and (change or 0) > 0 then
			gains[#gains + 1] = { n = change, t = GetTime() }
			C_Timer.After(1, match)
		end
	end)
end
