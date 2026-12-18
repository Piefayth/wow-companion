local T = WC.Trade
local reads = { Listed = function(auction)
	if NOT_LISTED or not LOOK then return end
	for _, rows in ipairs({ LOOK.rows or {}, LOOK.bids or {} }) do
		for _, r in ipairs(rows) do
			if r.auctionID == auction then
				return { id = LOOK.id, minBid = r.minBid, buyout = r.each, mine = r.mine, bidder = r.bidder }
			end
		end
	end
end }
