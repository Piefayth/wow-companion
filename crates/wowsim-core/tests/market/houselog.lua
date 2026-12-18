local queue = Market.queue
local M, out = WC.Market, {}
local function frames() while #TIMERS > 0 do table.remove(TIMERS, 1)() end end
-- a visit: the scan sent, the throttle drops it, nothing answers before the house closes
FIRE("AUCTION_HOUSE_SHOW")
CLOCKT = 101
assert(M.Scan())
CLOCKT = 101.5
FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
CLOCKT = 130
FIRE("AUCTION_HOUSE_CLOSED")
out.dropped = WowCompanionMarketDB.houseLog[1]
-- the next: the scan and a look sent and answered (the look by its own item's results, not another's)
WowCompanionMarketDB.scanAsked = 0
LIST = { { 7, 1, 100 } }
CLOCKT = 200
FIRE("AUCTION_HOUSE_SHOW")
CLOCKT = 201
assert(M.Scan())
CLOCKT = 201.2
FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
FIRE("REPLICATE_ITEM_LIST_UPDATE")
frames()
CLOCKT = 210
local function look(id)
	queue.Add("look", id, function(ah) ah.SendSearchQuery({ itemID = id }, {}, true) end, function() end)
end
local function answer(id)
	local event = "COMMODITY_SEARCH_RESULTS_UPDATED"
	FIRE(event, id)
	queue.Done(id, event, id)
	queue.Pump()
end
look(2589)
CLOCKT = 210.3
answer(2590)
CLOCKT = 210.4
FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
answer(2589)
answer(2589)
answer(2589)
CLOCKT = 220
look(3000)
look(4000)
look(3000)
CLOCKT = 221
FIRE("AUCTION_HOUSE_SHOW_ERROR", 7)
CLOCKT = 225
answer(3000)
answer(4000)
CLOCKT = 225.5
answer(3000)
FIRE("AUCTION_HOUSE_CLOSED")
out.answered = WowCompanionMarketDB.houseLog[2]
out.scanRead = M.Latest("Horde") ~= nil
-- a visit a logout ends, then more visits than are kept; the player's listings as each list came: how
-- many, and whether the house had sent them all (one came empty before the answer, 2026-12-10)
FIRE("AUCTION_HOUSE_SHOW")
local owned, full = 0, false
C_AuctionHouse.GetNumOwnedAuctions = function() return owned end
C_AuctionHouse.HasFullOwnedAuctionResults = function() return full end
FIRE("OWNED_AUCTIONS_UPDATED")
owned, full = 5, true
FIRE("OWNED_AUCTIONS_UPDATED")
FIRE("PLAYER_LOGOUT")
out.logout = WowCompanionMarketDB.houseLog[3].ended
out.owned = WowCompanionMarketDB.houseLog[3].lines
for _ = 1, 30 do FIRE("AUCTION_HOUSE_SHOW") FIRE("AUCTION_HOUSE_CLOSED") end
out.kept = #WowCompanionMarketDB.houseLog
-- no house open: nothing recorded
FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
out.keptAfter = #WowCompanionMarketDB.houseLog
local d,a=out.dropped,out.answered
want("dropped send",d.sends,"#1 1.00 ReplicateItems ready | throttle: THROTTLED_SENT +0.00, THROTTLED_DROPPED +0.50 | answer: AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED +0.50")
want("timeline",d.lines,"0.00 SHOW\n1.00 >ReplicateItems ready\n1.00 THROTTLED_SENT\n1.50 THROTTLED_DROPPED\n30.00 CLOSED")
assert(d.ended=="closed" and d.house=="Horde" and d.who=="Tester")
want("sends",a.sends,table.concat({"#1 1.00 ReplicateItems ready | throttle: THROTTLED_SENT +0.00, THROTTLED_RESPONSE +0.20 | answer: REPLICATE_ITEM_LIST_UPDATE +0.20",
                "#2 10.00 SendSearchQuery 2589 ready | throttle: THROTTLED_SENT +0.00, THROTTLED_RESPONSE +0.40 | answer: COMMODITY_SEARCH_RESULTS_UPDATED 2589 +0.40",
                "#3 20.00 SendSearchQuery 3000 ready | throttle: THROTTLED_SENT +0.00 | answer: AUCTION_HOUSE_SHOW_ERROR 7 +1.00",
                "#4 21.00 SendSearchQuery 4000 ready | throttle: THROTTLED_SENT +0.00 | answer: COMMODITY_SEARCH_RESULTS_UPDATED 4000 +4.00",
                "#5 25.00 SendSearchQuery 3000 ready | throttle: THROTTLED_SENT +0.00 | answer: COMMODITY_SEARCH_RESULTS_UPDATED 3000 +0.50"},"\n"))
assert(contains(a.lines,"COMMODITY_SEARCH_RESULTS_UPDATED 2589 x3"))
assert(out.scanRead and out.logout=="logout")
assert(contains(out.owned,"OWNED_AUCTIONS_UPDATED 0 partial\n") and contains(out.owned,"OWNED_AUCTIONS_UPDATED 5 full"))
assert(out.kept==20 and out.keptAfter==20)
