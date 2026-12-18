CLOCKT, READY = 100, true
GetTime = function() return CLOCKT end
C_AuctionHouse.IsThrottledMessageSystemReady = function() return READY end
-- the game's throttle says it sent each message, inside the call
C_AuctionHouse.ReplicateItems = function() FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT") end
C_AuctionHouse.SendSearchQuery = function() FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT") end
