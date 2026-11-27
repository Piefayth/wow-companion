-- The Merchant's Favor a hand-in gives, measured (2026-11-26: no game data holds it, and
-- plans ran on the beta fan sites' numbers). A Sealed crate leaving the bags and Favor
-- rising within a few seconds of each other, in either order, is one turn-in:
-- WowCompanionAgentDB.favorLog[sealedID] = { per = Favor each, n = crates, at = time() },
-- the newest kept. tools/plan.py reads it. Only reads.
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
	WowCompanionAgentDB.favorLog = WowCompanionAgentDB.favorLog or {}
	WowCompanionAgentDB.favorLog[d.id] = { per = favor / d.n, n = d.n, at = time() }
	gains, drops = {}, {}
end

function M:Enable()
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
