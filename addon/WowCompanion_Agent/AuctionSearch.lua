-- The auction house for the controller: buying by the press (WCAHBuy,
-- WCAHBuyEach; a commodity through the house's quote, any other item as the
-- cheapest buyout of its listings) and reading the player's own last search
-- (WCAHResults). Nothing of ours fills its search box: text our code puts there
-- is tainted, and the search the player then started ran tainted and wrote the
-- results list tainted; the cursor failed on every move in it until a reload
-- (measured 2026-11-15). The controller keyboard (Simple Controller: Keyboard) asks the
-- game directly instead. Favorites are not used (the player, 2026-11-20).

-- What the last search found, one line per row (name, item key, count, lowest
-- price), for an agent reading the listings; it only reads.
function WCAHResults()
	local lines = {}
	for i, row in ipairs(C_AuctionHouse.GetBrowseResults() or {}) do
		local key = row.itemKey
		local info = C_AuctionHouse.GetItemKeyInfo(key)
		lines[i] = ("%s  key %d/%d/%d  x%d  from %s"):format(info and info.itemName or "?", key.itemID,
			key.itemLevel or 0, key.itemSuffix or 0, row.totalQuantity or 0, GetMoneyString(row.minPrice or 0))
	end
	return table.concat(lines, "\n")
end

local quote
-- an item's link for a notice, its ID until the game has it cached
local function name(id)
	return select(2, C_Item.GetItemInfo(id)) or ("item " .. id)
end
local skipped = {} -- itemID -> true: not listed or failed this visit (WCAHBuyEach)
-- itemID -> whether the house sells it as a commodity: the item key's info when
-- the client has it, else which kind of results a search for it brought back
local commodity = {}
-- a purchase arrives by mail, so the bags do not show it yet: kept across
-- reloads until it is owned
local function bought(q)
	WowCompanionAgentDB.bought = WowCompanionAgentDB.bought or {}
	WowCompanionAgentDB.bought[q.id] = true
	WC.Send("AH_BOUGHT", q.id, q.n)
	WC.Say(("Bought %s x%d; it comes by mail."):format(name(q.id), q.n))
	quote = nil
end
local buying = CreateFrame("Frame")
buying:SetScript("OnEvent", function(_, event, code, total)
	if event == "AUCTION_HOUSE_CLOSED" then wipe(skipped) return end
	if not quote then return end
	if event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
		if code ~= quote.id or quote.total then return end
		commodity[code] = true
		WC.Say(("%s is sold by quantity: press again for the price."):format(name(code)))
		quote = nil
	elseif event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED" then
		if code.itemID ~= quote.id or quote.auctionID then return end
		commodity[quote.id] = false
		if quote.n ~= 1 then
			WC.Say(("%s is sold one listing at a time: buy it one at a time."):format(name(quote.id)))
			quote = nil
			return
		end
		for i = 1, C_AuctionHouse.GetNumItemSearchResults(code) do
			local r = C_AuctionHouse.GetItemSearchResultInfo(code, i)
			if r and r.buyoutAmount and not r.containsOwnerItem and (not quote.total or r.buyoutAmount < quote.total) then
				quote.auctionID, quote.total = r.auctionID, r.buyoutAmount
			end
		end
		if quote.total then
			WC.Say(("%s for %s. Press again to buy."):format(name(quote.id), GetMoneyString(quote.total)))
		else
			skipped[quote.id] = true
			WC.Say(("%s: none listed with a buyout."):format(name(quote.id)))
			quote = nil
		end
	elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
		if code ~= quote.auctionID then return end
		bought(quote)
	elseif event == "COMMODITY_PRICE_UPDATED" then
		quote.total = total
		WC.Say(("%s x%d for %s. Press again to buy."):format(name(quote.id), quote.n, GetMoneyString(total)))
		-- the window's legend names the price until the quote runs out
		C_Timer.After(C_AuctionHouse.GetQuoteDurationRemaining() + 0.1, WC.Jobs.Refresh)
	elseif event == "COMMODITY_PRICE_UNAVAILABLE" then
		skipped[quote.id] = true
		WC.Say(("%s: not enough listed at any price."):format(name(quote.id)))
		quote = nil
	elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
		bought(quote)
	elseif event == "COMMODITY_PURCHASE_FAILED" then
		skipped[quote.id] = true
		WC.Say(("Buying %s failed; press again for a new price."):format(name(quote.id)))
		quote = nil
	elseif event == "AUCTION_HOUSE_SHOW_ERROR" then
		WC.Say(("The auction house refused %s x%d (its error %s)."):format(name(quote.id), quote.n, tostring(code)))
		quote = nil
	end
end)
buying:HookScript("OnEvent", function() WC.Jobs.Refresh() end)
for _, e in ipairs({ "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE", "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED", "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_CLOSED", "ITEM_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_ADDED", "COMMODITY_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_PURCHASE_COMPLETED" }) do
	buying:RegisterEvent(e)
end

-- the price the house quoted for this many, while the next press would buy them
function WCAHQuote(itemID, quantity)
	if quote and quote.id == itemID and quote.n == quantity and quote.total
		and (quote.auctionID or C_AuctionHouse.GetQuoteDurationRemaining() > 0) then
		return quote.total
	end
end

function WCAHBuy(itemID, quantity)
	if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
		WC.Say("Open the auction house first.")
		return
	end
	local key = C_AuctionHouse.MakeItemKey(itemID)
	if commodity[itemID] == nil then
		local info = C_AuctionHouse.GetItemKeyInfo(key)
		if info then commodity[itemID] = info.isCommodity end
	end
	if WCAHQuote(itemID, quantity) then
		if quote.auctionID then
			C_AuctionHouse.PlaceBid(quote.auctionID, quote.total)
		else
			C_AuctionHouse.ConfirmCommoditiesPurchase(itemID, quantity)
		end
		return
	end
	quote = { id = itemID, n = quantity }
	if commodity[itemID] then
		C_AuctionHouse.StartCommoditiesPurchase(itemID, quantity)
	else
		-- a single item, or not known yet: the results say which
		local q = quote
		WC.Say(("Looking for %s on the house..."):format(name(itemID)))
		C_AuctionHouse.SendSearchQuery(key, { { sortOrder = Enum.AuctionHouseSortOrder.Buyout, reverseSort = false } }, false)
		C_Timer.After(5, function()
			if quote == q and not q.total then
				WC.Say(("The house did not answer the search for %s; press again."):format(name(itemID)))
				quote = nil
			end
		end)
	end
end

-- One of each listed item not owned (bags, bank, or bought and still in the
-- mail), a press at a time: a press prices the next missing one, the next
-- press buys it (WCAHBuy); one not listed, or failed, is passed over until the
-- house closes.
function WCAHBuyEach(ids)
	local bought = WowCompanionAgentDB.bought or {}
	if quote and quote.total and quote.n == 1 and tContains(ids, quote.id) then return WCAHBuy(quote.id, 1) end
	for _, id in ipairs(ids) do
		if C_Item.GetItemCount(id, true) > 0 then bought[id] = nil end
		if not skipped[id] and not bought[id] and C_Item.GetItemCount(id, true) == 0 then return WCAHBuy(id, 1) end
	end
	WC.Say("Nothing left to buy: you have one of each, or the rest are not listed.")
end
