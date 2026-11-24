-- The auction house for the controller: buying commodities by the press
-- (WCAHBuy, WCAHBuyEach) and reading the player's own last search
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
local buying = CreateFrame("Frame")
buying:SetScript("OnEvent", function(_, event, _, total)
	if event == "AUCTION_HOUSE_CLOSED" then wipe(skipped) return end
	if not quote then return end
	if event == "COMMODITY_PRICE_UPDATED" then
		quote.total = total
		WC.Say(("%s x%d for %s. Press again to buy."):format(name(quote.id), quote.n, GetMoneyString(total)))
	elseif event == "COMMODITY_PRICE_UNAVAILABLE" then
		skipped[quote.id] = true
		WC.Say(("%s: not enough listed at any price."):format(name(quote.id)))
		quote = nil
	elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
		-- a purchase arrives by mail, so the bags do not show it yet: kept
		-- across reloads until it is owned
		WowCompanionAgentDB.bought = WowCompanionAgentDB.bought or {}
		WowCompanionAgentDB.bought[quote.id] = true
		WC.Say(("Bought %s x%d; it comes by mail."):format(name(quote.id), quote.n))
		quote = nil
	elseif event == "COMMODITY_PURCHASE_FAILED" then
		skipped[quote.id] = true
		WC.Say(("Buying %s failed; press again for a new price."):format(name(quote.id)))
		quote = nil
	end
end)
for _, e in ipairs({ "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE", "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED", "AUCTION_HOUSE_CLOSED" }) do
	buying:RegisterEvent(e)
end

function WCAHBuy(itemID, quantity)
	if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
		WC.Say("Open the auction house first.")
		return
	end
	if quote and quote.id == itemID and quote.n == quantity and quote.total
		and C_AuctionHouse.GetQuoteDurationRemaining() > 0 then
		C_AuctionHouse.ConfirmCommoditiesPurchase(itemID, quantity)
		return
	end
	quote = { id = itemID, n = quantity }
	C_AuctionHouse.StartCommoditiesPurchase(itemID, quantity)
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
