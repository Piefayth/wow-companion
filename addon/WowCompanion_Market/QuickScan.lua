-- A quick scan, kept: Auctionator's default Full Scan (no Replicate) pages through
-- an empty browse, which hands over each item's lowest price and total units, not
-- its listings (C_AuctionHouse.GetBrowseResults). Market.lua learns what sold only
-- from a replicate scan; this keeps the cheaper scan's floors and counts, read as
-- such and never as departures. It never asks the house for anything: it reads the
-- browse once the house says it is whole and large enough to be the whole house (a
-- search the player types finds far fewer items).
--
-- WowCompanionMarketDB.quick: the last KEEP, oldest first, each
--   { id = "<house>@<time>/quick", house, taken, n items,
--     items = { [itemID] = "low,units" } } (every version of an item together)
-- The PC copies each new one for good (src/market.rs), as it does the scans.

local KEEP = 2
local WHOLE = 1000 -- items in a browse that can only be the whole house

local recorded -- this browse was kept already

local function keep()
	if recorded or not C_AuctionHouse.HasFullBrowseResults() then return end
	local results = C_AuctionHouse.GetBrowseResults() or {}
	if #results < WHOLE then return end
	recorded = true
	local house = WC.House.Here()
	local low, units, n = {}, {}, 0
	for _, r in ipairs(results) do
		local id = r.itemKey and r.itemKey.itemID
		if id and r.minPrice and r.minPrice > 0 then
			if not low[id] then n = n + 1 end
			if not low[id] or r.minPrice < low[id] then low[id] = r.minPrice end
			units[id] = (units[id] or 0) + (r.totalQuantity or 0)
		end
	end
	local items = {}
	for id, l in pairs(low) do items[id] = l .. "," .. units[id] end
	local taken = time()
	local db = WowCompanionMarketDB
	db.quick = db.quick or {}
	table.insert(db.quick, { id = ("%s@%d/quick"):format(house, taken), house = house, taken = taken, n = n, items = items })
	while #db.quick > KEEP do table.remove(db.quick, 1) end
	WC.Say(("Quick scan kept: %d items at the %s house. A reload hands it to the companion."):format(n, house))
end

local f = CreateFrame("Frame")
f:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
f:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
f:SetScript("OnEvent", function(_, event)
	-- UPDATED is a new browse (or its first page); ADDED its next pages
	if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then recorded = false end
	WC.Perf.Call("Market quick scan", keep)
end)

