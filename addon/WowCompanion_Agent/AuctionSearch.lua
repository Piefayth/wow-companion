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
	-- a piece of gear is listed under its item level as well as its ID (a key
	-- made from the ID alone left no favorite the star found, 2026-11-15);
	-- a commodity's level is 0
	local done, missed = {}, {}
	for _, id in ipairs(ids) do
		local name = C_Item.GetItemNameByID(id) or tostring(id)
		local level = C_Item.IsEquippableItem(id) and C_Item.GetDetailedItemLevelInfo(id) or 0
		local key = C_AuctionHouse.MakeItemKey(id, level)
		C_AuctionHouse.SetFavoriteItem(key, not off)
		local took = C_AuctionHouse.IsFavoriteItem(key) == not off
		local list = took and done or missed
		list[#list + 1] = name
	end
	WC.Say(("%s: %s.%s"):format(off and "No longer favorites" or "Favorites now", table.concat(done, ", "),
		#missed > 0 and (" Did not take: " .. table.concat(missed, ", ") .. ".") or ""))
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
