-- A house that sells by quantity from STOCK[id] = { { each, units }... }, cheapest first, and one by
-- one from SINGLES[id] = { { auction, each }... }. What is bought comes by mail, as the game's does.
AUCTION_WON_MAIL_SUBJECT = "Auction won: %s" -- the client's own
STOCK, SINGLES, CALLS, SEARCHED = {}, {}, {}, {}
local ah = C_AuctionHouse
local function call(...)
	assert(IsHardwareEvent() or select(1, ...) == "confirm")
	CALLS[#CALLS + 1] = table.concat({ ... }, ":")
end
local function units(id)
	local n = 0
	for _, r in ipairs(STOCK[id] or {}) do n = n + r[2] end
	return n
end
local function price(id, n)
	if units(id) < n then return end
	local total = 0
	for _, r in ipairs(STOCK[id]) do
		local k = math.min(n, r[2])
		total, n = total + k * r[1], n - k
	end
	return total
end
local function paid(id, n, total)
	SetMoney(GetMoney() - total)
	ReceiveMail("Auction House", ("Auction won: %s (%d)"):format(GetItemInfo(id), n), 0, { { id = id, count = n } })
end
function ah.GetItemKeyInfo(key)
	local name, _, q, _, _, _, _, _, _, icon = GetItemInfo(key.itemID)
	return { itemName = name, quality = q, iconFileID = icon, isCommodity = not SINGLES[key.itemID], isEquipment = false }
end
function ah.SendSearchQuery(key)
	C_Timer.After(0, function()
		FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
		if SINGLES[key.itemID] then FIRE("ITEM_SEARCH_RESULTS_UPDATED", key) else FIRE("COMMODITY_SEARCH_RESULTS_UPDATED", key.itemID) end
		FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
		FIRE("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
	end)
	SEARCHED[key.itemID] = (SEARCHED[key.itemID] or 0) + 1
end
function ah.GetNumCommoditySearchResults(id) return #(STOCK[id] or {}) end
ah.GetCommoditySearchResultsQuantity = units
function ah.GetCommoditySearchResultInfo(id, i)
	local r = STOCK[id][i]
	return { itemID = id, quantity = r[2], unitPrice = r[1], numOwnerItems = 0, containsOwnerItem = false,
		owners = { "Trader" }, totalNumberOfOwners = 1 }
end
function ah.GetNumItemSearchResults(key) return #(SINGLES[key.itemID] or {}) end
ah.GetItemSearchResultsQuantity = ah.GetNumItemSearchResults
function ah.GetItemSearchResultInfo(key, i)
	local r = SINGLES[key.itemID][i]
	local _, link = GetItemInfo(key.itemID)
	return { auctionID = r[1], itemKey = key, itemLink = link, quantity = 1, buyoutAmount = r[2], timeLeft = 2,
		containsOwnerItem = false, owners = { "Trader" } }
end
local out -- the purchase quoted
function ah.StartCommoditiesPurchase(id, n)
	call("start", id, n)
	C_Timer.After(0, function()
		out = price(id, n)
		if out then FIRE("COMMODITY_PRICE_UPDATED", out / n, out) else FIRE("COMMODITY_PRICE_UNAVAILABLE") end
	end)
end
function ah.CancelCommoditiesPurchase() out = nil CALLS[#CALLS + 1] = "cancel" end
function ah.ConfirmCommoditiesPurchase(id, n)
	call("confirm", id, n)
	local total = out
	C_Timer.After(0, function()
		local left = n
		while left > 0 do
			local r = STOCK[id][1]
			local k = math.min(left, r[2])
			r[2], left = r[2] - k, left - k
			if r[2] == 0 then table.remove(STOCK[id], 1) end
		end
		paid(id, n, total)
		FIRE("COMMODITY_PURCHASE_SUCCEEDED")
	end)
end
function ah.PlaceBid(auction, amount)
	call("bid", auction, amount)
	C_Timer.After(0, function()
		for id, rows in pairs(SINGLES) do
			for i, r in ipairs(rows) do
				if r[1] == auction then
					assert(r[2] == amount)
					table.remove(rows, i)
					paid(id, 1, amount)
					return FIRE("AUCTION_HOUSE_PURCHASE_COMPLETED", auction)
				end
			end
		end
	end)
end
function OpenHouse()
	FIRE("AUCTION_HOUSE_SHOW")
	FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", Enum.PlayerInteractionType.Auctioneer)
end
function CloseHouse()
	FIRE("AUCTION_HOUSE_CLOSED")
	FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", Enum.PlayerInteractionType.Auctioneer)
end
