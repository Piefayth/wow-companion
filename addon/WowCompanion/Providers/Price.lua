-- The price capability (see Engine.lua, Capabilities), copper per item:
-- auction(link) that exact version's price (random-suffix gear differs by far),
-- auction(itemID) the lowest of any version; kind(link) names the version;
-- vendor(item) what a vendor pays, 0 for an item no vendor buys; merchant(itemID)
-- what a merchant charges, nil until one selling it has been seen.

-- Built in: the game knows what a vendor pays (C_Item.GetItemInfo's sell price,
-- 0 when it has none; nil until the item is cached, then the caller asks again).
WC.Provide("price", "builtin", {
	vendor = function(id)
		return (select(11, C_Item.GetItemInfo(id)))
	end,
}, { rank = 0 })

-- Auctionator: prices from the player's own auction house scans
-- (Auctionator/Source/API), and what merchants charge, cached by it each time a
-- merchant's window is open (CacheVendorPrices: per item, limited stock left
-- out). Counts only while Auctionator is loaded.
local function api()
	local v1 = Auctionator and Auctionator.API and Auctionator.API.v1
	return type(v1) == "table" and v1 or nil
end
-- Its first key is the exact version; the rest fall back to other versions' prices.
local function versionKey(link)
	local keys
	Auctionator.Utilities.DBKeyFromLink(link, function(found) keys = found end)
	return keys and keys[1]
end
WC.Provide("price", "Auctionator", {
	auction = function(item)
		local A = api()
		if not (A and A.GetAuctionPriceByItemID and Auctionator.Database) then return nil end
		local ok, p
		if type(item) == "number" then
			ok, p = pcall(A.GetAuctionPriceByItemID, "WowCompanion", item)
		else
			ok, p = pcall(function()
				local key = versionKey(item)
				return key and Auctionator.Database:GetPrice(key)
			end)
		end
		if ok and type(p) == "number" and p > 0 then return p end
	end,
	kind = function(link)
		if not api() then return nil end
		local ok, key = pcall(versionKey, link)
		if ok then return key end
	end,
	merchant = function(id)
		local A = api()
		if not (A and A.GetVendorPriceByItemID) then return nil end
		local ok, p = pcall(A.GetVendorPriceByItemID, "WowCompanion", id)
		if ok and type(p) == "number" and p > 0 then return p end
	end,
}, { addon = "Auctionator", rank = 10 })
