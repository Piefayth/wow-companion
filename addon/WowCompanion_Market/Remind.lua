-- When to scan next, as one standing account errand (`everyone`: on every
-- character's list, done on all once any character scans; the scans are account wide). The player, 2026-11-30: four Horde scans a
-- day spread across the clock, for the trading fund's day-night study (L2's journal,
-- B3 and Q4), replacing the per-house "scan within 2 h / twice under 2 h apart"
-- errands of 2026-11-25 (board notices go by too fast: errands, not notices).
-- The errand is the slot open now, or the next one: its `due` is the slot's window
-- (the tracker's bar), and any Horde scan inside the slot completes it, whichever
-- character scanned; the next slot's errand follows. A slot that passes unscanned
-- gives way to the next. Its place is where the player last opened that house.
-- Needs WowCompanion_Errands.
local SLOTS = { -- local hours; late evening runs past midnight
	{ name = "morning", from = 6, to = 11 },
	{ name = "midday", from = 11, to = 15 },
	{ name = "late afternoon", from = 15, to = 19 },
	{ name = "late evening", from = 21, to = 26 },
}

local function windows(now)
	local t, out = date("*t", now), {}
	for d = -1, 1 do
		for _, s in ipairs(SLOTS) do
			out[#out + 1] = { name = s.name,
				from = time({ year = t.year, month = t.month, day = t.day + d, hour = s.from }),
				to = time({ year = t.year, month = t.month, day = t.day + d, hour = s.to }) }
		end
	end
	table.sort(out, function(a, b) return a.from < b.from end)
	return out
end

-- the first slot not over and not yet scanned in
local function slot(now, last)
	for _, w in ipairs(windows(now)) do
		if w.to > now and not (last and last >= w.from) then return w end
	end
end

local timer
local function keep()
	local E = WC.Errands
	if not (E and E.Add and E.List) then return end
	local h = WC.Market.Home()
	local s = WC.Market.Latest(h)
	local now = time()
	local w = slot(now, s and s.taken)
	if not w then return end
	local text = ("Scan the %s auction house (%s)"):format(h, w.name)
	local note = w.from > now
		and ("From %s to %s. A second scan within 2 h of it also shows what sold."):format(date("%H:%M", w.from), date("%H:%M", w.to))
		or ("Until %s. A second scan within 2 h of it also shows what sold."):format(date("%H:%M", w.to))
	-- the per-character copies made before account errands (2026-11-30), on every
	-- character, so another character's list is clean before it logs on
	for k, c in pairs(WowCompanionErrandsDB or {}) do
		if k ~= "account" and type(c) == "table" and type(c.items) == "table" then
			for i = #c.items, 1, -1 do
				local e = c.items[i]
				if e.done and e.done.scanned and not e.doneAt then table.remove(c.items, i) end
			end
		end
	end
	local mine
	for _, e in ipairs(E.List()) do
		if e.done.scanned then
			if not mine and e.everyone and e.done.scanned.house == h and e.done.scanned.after == w.from then mine = e
			else E.Remove(e.id) end -- other houses, a passed slot
		end
	end
	local fields = { text = text, note = note, due = { from = w.from, to = w.to },
		place = WowCompanionMarketDB.where and WowCompanionMarketDB.where[h] }
	if mine then
		E.Edit(mine.id, fields)
	else
		fields.done = { scanned = { house = h, after = w.from } }
		fields.everyone = true
		local _, why = E.Add(fields)
		if why then WC.Say("Market: no scan errand: " .. why) end
	end
	if timer then timer:Cancel() end
	local at = (w.from > now and w.from or w.to) - now + 1
	timer = C_Timer.NewTimer(at, function() timer = nil keep() end)
end

local M = WC.Module("MarketRemind")
function M:Enable()
	keep()
	-- after Errands has completed the old errand on the same message
	self:On("MARKET_SCAN", function() C_Timer.After(0, keep) end)
	self:Event("AUCTION_HOUSE_SHOW", function()
		local h = WC.House.Here()
		local map = C_Map.GetBestMapForUnit("player")
		local pos = map and C_Map.GetPlayerMapPosition(map, "player")
		if not (h and pos) then return end
		WowCompanionMarketDB.where = WowCompanionMarketDB.where or {}
		WowCompanionMarketDB.where[h] = { map = map, x = pos.x * 100, y = pos.y * 100 }
	end)
end
