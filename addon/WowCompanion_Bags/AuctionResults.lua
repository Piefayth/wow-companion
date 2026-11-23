-- What became of the player's own posts: exact, unlike the scans' estimate.
-- WowCompanionBagsDB.results = { open = { [auctionID] = { id, length, at } },
-- items = { [itemID] = { [length] = { sold, expired } } } }. A post is settled
-- when the house reports it sold (the owned list, while the house is open) or
-- expired; one it never reports is dropped after FORGET.
-- WC.AuctionResults.Failed(id, length): it expired there at least TWICE and never sold.
local M = WC.Module("AuctionResults")
local TWICE, FORGET = 2, 7 * 86400

local function db()
	WowCompanionBagsDB.results = WowCompanionBagsDB.results or { open = {}, items = {} }
	return WowCompanionBagsDB.results
end

local function settle(auctionID, outcome)
	local r = db()
	local post = r.open[auctionID]
	if not post then return end
	r.open[auctionID] = nil
	r.items[post.id] = r.items[post.id] or {}
	local at = r.items[post.id][post.length] or { sold = 0, expired = 0 }
	r.items[post.id][post.length] = at
	at[outcome] = at[outcome] + 1
	WC.Send("AUCTION_PLAN_CHANGED")
end

WC.AuctionResults = {
	Failed = function(id, length)
		local item = db().items[id]
		local at = item and item[length]
		return at ~= nil and at.sold == 0 and at.expired >= TWICE
	end,
}

function M:Enable()
	local r, now = db(), time()
	for auctionID, post in pairs(r.open) do
		if now - post.at > FORGET then r.open[auctionID] = nil end
	end
	self:On("AUCTION_POSTED", function(auctionID, id, length)
		if auctionID and auctionID > 0 then db().open[auctionID] = { id = id, length = length, at = time() } end
	end)
	self:Event("AUCTION_HOUSE_AUCTIONS_EXPIRED", function(auctionID) settle(auctionID, "expired") end)
	self:Event("OWNED_AUCTIONS_UPDATED", function()
		for i = 1, C_AuctionHouse.GetNumOwnedAuctions() do
			local a = C_AuctionHouse.GetOwnedAuctionInfo(i)
			if a and a.status == Enum.AuctionStatus.Sold then settle(a.auctionID, "sold") end
		end
	end)
end
