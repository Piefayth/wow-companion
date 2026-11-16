-- Finding things in Blizzard's own auction house, for the controller.
-- Nothing of ours may fill its search box: text our code puts there is tainted,
-- and the search the player then started read it, ran tainted, and wrote the
-- results list tainted; the cursor failed on every move in it until a reload
-- (measured 2026-11-15, the moment of their Search press). Instead a press runs
--   /run WCAHFavorite({ itemID, ... })
-- which marks those items as the auction house's favorites (kept by the game),
-- and the player presses Blizzard's own favorites star by the search box: the
-- search is wholly theirs. WCAHFavorite(ids, true) unmarks them.
function WCAHFavorite(ids, off)
	if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
		WC.Say("Open the auction house first.")
		return
	end
	local names = {}
	for _, id in ipairs(ids) do
		C_AuctionHouse.SetFavoriteItem(C_AuctionHouse.MakeItemKey(id), not off)
		names[#names + 1] = C_Item.GetItemNameByID(id) or tostring(id)
	end
	WC.Say((off and "No longer favorites: %s." or "Favorites now: %s. Press the star by the search box.")
		:format(table.concat(names, ", ")))
end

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
