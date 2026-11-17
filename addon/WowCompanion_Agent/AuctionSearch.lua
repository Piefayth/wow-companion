-- Finding things in Blizzard's own auction house, for the controller.
-- Nothing of ours may fill its search box: text our code puts there is tainted,
-- and the search the player then started read it, ran tainted, and wrote the
-- results list tainted; the cursor failed on every move in it until a reload
-- (measured 2026-11-15, the moment of their Search press). Instead a press runs
--   /run WCAHFavorite({ itemID, ... })
-- which searches the auction house for each item's name (the game's own query,
-- no Blizzard Lua run by us) and marks as favorites its listed kinds (each
-- suffix and item level is its own listing, 2026-11-17) with the suffix asked
-- for, WCAHFavorite(ids, "of the Tiger"), or no suffix; every other kind of
-- those items is unmarked. Never open a listing (SendSearchQuery) from here:
-- Blizzard's window handles its results, and the cursor failed in the list
-- after a run that did (2026-11-17). The player then presses Blizzard's own
-- favorites star by the search box. Pressed away from the auction house, it
-- waits for it to open.
local waiting, queue, current, found, worse, none

local function finish()
	local parts = {}
	if #found > 0 then parts[#parts + 1] = "Marked: " .. table.concat(found, ", ") .. "." end
	if #worse > 0 then parts[#parts + 1] = "On sale, not that suffix: " .. table.concat(worse, ", ") .. "." end
	if #none > 0 then parts[#parts + 1] = "Nobody is selling: " .. table.concat(none, ", ") .. "." end
	if #found > 0 then parts[#parts + 1] = "Press the star by the search box." end
	WC.Say(table.concat(parts, " "))
	queue, current = nil, nil
end

local nextSearch

-- one item's tally, once each of its listed kinds has been judged
local function itemDone()
	local c = current
	if c.marked > 0 then
		found[#found + 1] = c.marked > 1 and ("%s (%d kinds)"):format(c.name, c.marked) or c.name
	elseif c.listed > 0 then
		worse[#worse + 1] = c.name
	else
		none[#none + 1] = c.name
	end
	nextSearch()
end

-- A listed kind is marked when it is the suffix asked for (or the item has
-- none), unmarked when not. A search row carries no stats (its appearanceLink
-- scored as nothing, 2026-11-17), and a suffix ID built into a link gave the
-- plain item's stats, so the suffix is picked by its name.
local function judge(row)
	local info = C_AuctionHouse.GetItemKeyInfo(row.itemKey)
	local name = info and info.itemName or ""
	local base = C_Item.GetItemNameByID(row.itemKey.itemID) or name
	local suffix = name ~= base and name:sub(#base + 2) or nil
	local mark = not suffix or not current.suffix or suffix == current.suffix
	C_AuctionHouse.SetFavoriteItem(row.itemKey, mark)
	return mark
end

local function listed()
	for _, row in ipairs(C_AuctionHouse.GetBrowseResults() or {}) do
		if row.itemKey.itemID == current.id then
			local sold = (row.totalQuantity or 0) > 0
			if sold then current.listed = current.listed + 1 end
			if judge(row) and sold then current.marked = current.marked + 1 end
		end
	end
	itemDone()
end

nextSearch = function()
	current = table.remove(queue, 1)
	if not current then return finish() end
	current.marked, current.listed = 0, 0
	local asked = current
	C_AuctionHouse.SendBrowseQuery({ searchString = current.name, sorts = {}, filters = {} })
	-- a search that never answers moves on
	C_Timer.After(10, function()
		if current == asked then
			none[#none + 1] = asked.name .. " (no answer)"
			nextSearch()
		end
	end)
end

local function start(ids, suffix)
	queue, found, worse, none = {}, {}, {}, {}
	for _, id in ipairs(ids) do
		queue[#queue + 1] = { id = id, name = C_Item.GetItemNameByID(id) or tostring(id), suffix = suffix }
	end
	WC.Say("Searching the auction house...")
	nextSearch()
end

local events = CreateFrame("Frame")
for _, e in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED",
	"AUCTION_HOUSE_BROWSE_FAILURE" }) do
	events:RegisterEvent(e)
end
events:SetScript("OnEvent", function(_, event)
	if event == "AUCTION_HOUSE_SHOW" then
		if waiting then
			local w = waiting
			waiting = nil
			start(w.ids, w.suffix)
		end
	elseif not current then
		return
	elseif event == "AUCTION_HOUSE_CLOSED" then
		WC.Say("The auction house closed before the search finished.")
		queue, current = nil, nil
	elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
		listed()
	else
		none[#none + 1] = current.name .. " (search failed)"
		nextSearch()
	end
end)

function WCAHFavorite(ids, suffix)
	if queue then return WC.Say("Still searching.") end
	if AuctionHouseFrame and AuctionHouseFrame:IsShown() then
		start(ids, suffix)
	else
		waiting = { ids = ids, suffix = suffix }
		WC.Say("Searches when you open the auction house.")
	end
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
