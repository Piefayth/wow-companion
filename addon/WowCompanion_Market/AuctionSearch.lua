-- The player's own last auction house search, read (WCAHResults); buying is
-- Market's (Trade.lua). Nothing of ours fills its search box: text our code puts there
-- is tainted, and the search the player then started ran tainted and wrote the
-- results list tainted; the cursor failed on every move in it until a reload
-- (measured 2026-11-15). The controller keyboard (Simple Controller: Keyboard) asks the
-- game directly instead. Favorites are not used (the player, 2026-11-20).

-- What the last search found, one line per row (name, item key, count, lowest
-- price each, in coins), for an agent reading the listings; it only reads.
function WCAHResults()
	local lines = {}
	for i, row in ipairs(C_AuctionHouse.GetBrowseResults() or {}) do
		local key = row.itemKey
		local info = C_AuctionHouse.GetItemKeyInfo(key)
		lines[i] = ("%s  key %d/%d/%d  x%d  from %s"):format(info and info.itemName or "?", key.itemID,
			key.itemLevel or 0, key.itemSuffix or 0, row.totalQuantity or 0, WC.Trade.Coins(row.minPrice or 0))
	end
	return table.concat(lines, "\n")
end
