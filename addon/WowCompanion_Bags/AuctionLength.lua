-- How long one post stays up. The settings page's length is the floor; a post
-- goes longer only on high confidence, and never shorter:
-- - the trade record (WC.Trade.Failed): it expired twice at this length and never sold;
-- - demand (WC.Market.Demand): at least MIN_SALES separate scans saw units leave
--   at or under this price, over WC.Market.MIN_DAYS covered, the newest scan
--   within MAX_AGE hours. The wait is the units to sell through (those ahead, then this post)
--   over units a day; the length is the shortest that is COVER times the wait.
-- A longer post whose deposit would eat its whole gain over a vendor stays at the floor.
-- WC.AuctionLength.For(e, depositOf) returns the length (1..3) and why it is
-- not the floor (nil at the floor). depositOf(length): nil away from the house.
local E = WC.BagsEval
local MIN_SALES, MAX_AGE, COVER = 3, 24, 2

local function names() return { AUCTION_DURATION_ONE, AUCTION_DURATION_TWO, AUCTION_DURATION_THREE } end
local function hoursOf(length) return tonumber(names()[length]:match("%d+")) end

local function byDemand(e)
	if not WC.Market then return nil end
	local d = WC.Market.Demand(E.house or WC.Market.Home(), e.id, e.p)
	if not d or d.days < WC.Market.MIN_DAYS or d.sales < MIN_SALES or d.age > MAX_AGE then return nil end
	local wait = (d.ahead + e.q) / d.perHour
	local why = ("~%.1f sold a day, %d ahead of you"):format(d.perHour * 24, d.ahead)
	for length = 1, 3 do
		local hours = hoursOf(length)
		if not hours then return nil end
		if hours >= wait * COVER then return length, why end
	end
	return 3, why
end

WC.AuctionLength = {
	Names = names,
	For = function(e, depositOf)
		local floor = E.Rule().length
		local length, why = floor, nil
		local wanted, reason = byDemand(e)
		if wanted and wanted > length then length, why = wanted, reason end
		while length < 3 and WC.Trade.Failed(e.id, length) do
			length, why = length + 1, "expired twice at the shorter length"
		end
		if length > floor and depositOf then
			local deposit = depositOf(length)
			if not deposit or deposit >= e.q * (e.p * (1 - E.Cut()) - e.v) then return floor, nil end
		end
		return length, why
	end,
}
