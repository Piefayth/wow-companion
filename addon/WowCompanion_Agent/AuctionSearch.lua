-- Finding things in Blizzard's own auction house, for the controller.
-- Nothing of ours may fill its search box: text our code puts there is tainted,
-- and the search the player then started read it, ran tainted, and wrote the
-- results list tainted; the cursor failed on every move in it until a reload
-- (measured 2026-11-15, the moment of their Search press). Instead a press runs
--   /run WCAHFavorite({ itemID, ... })
-- which searches the auction house for each item's name (the game's own query,
-- no Blizzard Lua run by us) and marks every listed variant of it (each suffix
-- and item level is its own listing; the plain item made up for them showed
-- "none available", 2026-11-17) as a favorite. The player then presses
-- Blizzard's own favorites star by the search box: that search is wholly theirs.
-- Pressed away from the auction house, it waits for it to open.
local waiting, queue, current, found, none

local function finish()
	local parts = {}
	if #found > 0 then parts[#parts + 1] = "Favorites now: " .. table.concat(found, ", ") .. "." end
	if #none > 0 then parts[#parts + 1] = "Nobody is selling: " .. table.concat(none, ", ") .. "." end
	parts[#parts + 1] = #found > 0 and "Press the star by the search box." or ""
	WC.Say(table.concat(parts, " "))
	queue, current = nil, nil
end

local function nextSearch()
	current = table.remove(queue, 1)
	if not current then return finish() end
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

local function take()
	local rows = 0
	for _, row in ipairs(C_AuctionHouse.GetBrowseResults() or {}) do
		local key = row.itemKey
		if key.itemID == current.id and (row.totalQuantity or 0) > 0 then
			C_AuctionHouse.SetFavoriteItem(key, true)
			rows = rows + 1
		end
	end
	if rows > 0 then
		found[#found + 1] = rows > 1 and ("%s (%d kinds)"):format(current.name, rows) or current.name
	else
		none[#none + 1] = current.name
	end
	nextSearch()
end

local function start(ids)
	queue, found, none = {}, {}, {}
	for _, id in ipairs(ids) do
		queue[#queue + 1] = { id = id, name = C_Item.GetItemNameByID(id) or tostring(id) }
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
			local ids = waiting
			waiting = nil
			start(ids)
		end
	elseif not current then
		return
	elseif event == "AUCTION_HOUSE_CLOSED" then
		WC.Say("The auction house closed before the search finished.")
		queue, current = nil, nil
	elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
		take()
	else
		none[#none + 1] = current.name .. " (search failed)"
		nextSearch()
	end
end)

function WCAHFavorite(ids)
	if queue then return WC.Say("Still searching.") end
	if AuctionHouseFrame and AuctionHouseFrame:IsShown() then
		start(ids)
	else
		waiting = ids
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
