-- When to scan again, kept as one standing errand per house scanned (the
-- player, 2026-11-25: board notices go by too fast for this). A listing gone
-- between two scans counts as sold only if its time band could not have run out
-- between them (Market.lua, leftBetween), so the gap between a house's scans
-- decides how much of it is evidence: under the long band's least time left
-- (2 h), the long and very long listings count; under the very long band's
-- (12 h), only those; past it, none. The errand carries the time to scan by
-- (its `due`, the tracker's bar), and once that has passed says to scan twice
-- under 2 h apart; it completes at that house's next scan (Errands' `scanned`),
-- whichever character scanned (the scans are account wide), and the scan
-- makes the next one. Its place is where the player last opened
-- that house. Needs WowCompanion_Errands.
local counts = {} -- scan id -> listings in each band
local function share(scan, gap)
	local c = counts[scan.id]
	if not c then
		c = {}
		for _, raw in pairs(scan.items) do
			for band in raw:gmatch("%d+,%d+,(%-?%d+)") do c[band] = (c[band] or 0) + 1 end
		end
		counts[scan.id] = c
	end
	local all, counted = 0, 0
	for band, n in pairs(c) do
		all = all + n
		if (scan.bands[tonumber(band) - 1] or 0) > gap then counted = counted + n end
	end
	return all > 0 and math.floor(counted * 100 / all + 0.5) or 0
end

local function errandOf(h)
	for _, e in ipairs(WC.Errands.List()) do
		if e.done.scanned and e.done.scanned.house == h then return e end
	end
end

local timers = {}
local function keep(h)
	local E, s = WC.Errands, WC.Market.Latest(h)
	if not (E and E.Add and s and s.bands and s.bands[2]) then return end
	local window = s.bands[2]
	local due = s.taken + window
	local text, note
	if due > time() then
		text = ("Scan the %s auction house"):format(h)
		note = ("Within 2 h of the last scan, %d%% of its listings' sales count; after, %d%%."):format(
			share(s, window - 1), share(s, window))
	else
		text = ("Scan the %s auction house twice, under 2 h apart"):format(h)
		note = ("Its last scan was %s; a pair under 2 h apart counts %d%% of the listings' sales."):format(
			date("%d %b %H:%M", s.taken), share(s, window - 1))
	end
	local at = WowCompanionMarketDB.where and WowCompanionMarketDB.where[h]
	local fields = { text = text, note = note, place = at, due = due > time() and { from = s.taken, to = due } or false }
	local e = errandOf(h)
	-- one set for an older scan (another character's scan since): done, a new one in its place
	if e and (e.done.scanned.after or 0) < s.taken then
		E.Remove(e.id)
		e = nil
	end
	if e then
		E.Edit(e.id, fields)
	else
		fields.done = { scanned = { house = h, after = s.taken } }
		fields.due = fields.due or nil
		local _, why = E.Add(fields)
		if why then WC.Say("Market: no scan errand: " .. why) end
	end
	if timers[h] then timers[h]:Cancel() timers[h] = nil end
	if due > time() then timers[h] = C_Timer.NewTimer(due - time() + 1, function() timers[h] = nil keep(h) end) end
end

local M = WC.Module("MarketRemind")
function M:Enable()
	for _, h in ipairs({ WC.Market.Home(), WC.Market.Neutral() }) do keep(h) end
	-- after Errands has completed the old errand on the same message
	self:On("MARKET_SCAN", function(scan) C_Timer.After(0, function() keep(scan.house) end) end)
	self:Event("AUCTION_HOUSE_SHOW", function()
		local h = WC.House.Here()
		local map = C_Map.GetBestMapForUnit("player")
		local pos = map and C_Map.GetPlayerMapPosition(map, "player")
		if not (h and pos) then return end
		WowCompanionMarketDB.where = WowCompanionMarketDB.where or {}
		WowCompanionMarketDB.where[h] = { map = map, x = pos.x * 100, y = pos.y * 100 }
	end)
end
