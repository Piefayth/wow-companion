C_Map = { GetBestMapForUnit = function() end } geterrorhandler = function() return function() end end UnitGUID = function() return 'Player-1' end
UnitFactionGroup = UnitFactionGroup or function() return 'Horde' end
SimpleControllerKeyboard = { SetBuyer = function(owner) KEYBOARD = owner end }
ACTED = {}
local function did(name) ACTED[#ACTED + 1] = name end
local known = { IsThrottledMessageSystemReady = function() return true end, MakeItemKey = function(id) return { itemID = id } end,
	GetItemKeyInfo = function(key) return { isCommodity = key.itemID ~= 25 } end, CanCancelAuction = function() return true end,
	GetCancelCost = function() return 0 end, GetNumOwnedAuctions = function() return 1 end,
	GetOwnedAuctionInfo = function() return { auctionID = 1, itemKey = { itemID = 4234 }, quantity = 1, buyoutAmount = 5, status = 0 } end,
	GetQuoteDurationRemaining = function() return 10 end, GetNumBids = function() return 0 end, HasFullBidResults = function() return true end, IsSellItemValid = function() return true end,
	HasFullOwnedAuctionResults = function() return not PARTIAL end }
C_AuctionHouse = setmetatable({}, { __index = function(_, k)
	if known[k] then return known[k] end
	return function() if REFUSED[k] then did("C_AuctionHouse." .. k) end end
end })
