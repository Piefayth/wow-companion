-- Finding things in Blizzard's own auction house, for the controller.
-- Nothing of ours may fill its search box: text our code puts there is tainted,
-- and the search the player then started read it, ran tainted, and wrote the
-- results list tainted; the cursor failed on every move in it until a reload
-- (measured 2026-11-15, the moment of their Search press). Instead a press runs
--   /run WCAHFavorite({ itemID, ... })
-- which searches the auction house for each item's name (the game's own query,
-- no Blizzard Lua run by us), opens each listed variant (each suffix and item
-- level is its own listing, 2026-11-17) for a real item link, and marks as a
-- favorite only the variants the gear capability judges an upgrade, unmarking
-- the rest. The player then presses Blizzard's own favorites star by the search
-- box: that search is wholly theirs. Pressed away from the auction house, it
-- waits for it to open. With no gear scorer every listed variant is marked.
local waiting, queue, current, found, worse, none, unjudged

local function finish()
	local parts = {}
	if #found > 0 then parts[#parts + 1] = "Upgrades marked: " .. table.concat(found, ", ") .. "." end
	if #worse > 0 then parts[#parts + 1] = "On sale but no upgrade: " .. table.concat(worse, ", ") .. "." end
	if #none > 0 then parts[#parts + 1] = "Nobody is selling: " .. table.concat(none, ", ") .. "." end
	if unjudged then parts[#parts + 1] = "No gear scorer loaded, so every kind was marked." end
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

local function sameKey(a, b)
	return a.itemID == b.itemID and (a.itemLevel or 0) == (b.itemLevel or 0)
		and (a.itemSuffix or 0) == (b.itemSuffix or 0)
end

-- a step that never answers moves on
local function timeout(asked, onMiss)
	C_Timer.After(10, function()
		if current and current.asked == asked then onMiss() end
	end)
end

local function nextKey()
	local key = table.remove(current.keys, 1)
	if not key then return itemDone() end
	current.asked = key
	C_AuctionHouse.SendSearchQuery(key, {}, false)
	timeout(key, nextKey)
end

-- one listed kind, with its link: marked when it is an upgrade, unmarked when not
local function judge(key)
	local info = C_AuctionHouse.GetItemSearchResultInfo(key, 1)
	local link = info and info.itemLink
	local gear = WC.Use("gear")
	local better
	if gear and WC.Has("gear", "upgrade") and link then
		better = gear.upgrade(link)
	end
	if better == nil then unjudged = true end
	local mark = better ~= false
	C_AuctionHouse.SetFavoriteItem(key, mark)
	if mark then current.marked = current.marked + 1 end
	nextKey()
end

local function listed()
	current.keys, current.asked = {}, nil
	for _, row in ipairs(C_AuctionHouse.GetBrowseResults() or {}) do
		if row.itemKey.itemID == current.id and (row.totalQuantity or 0) > 0 then
			current.keys[#current.keys + 1] = row.itemKey
		end
	end
	current.listed = #current.keys
	nextKey()
end

nextSearch = function()
	current = table.remove(queue, 1)
	if not current then return finish() end
	current.marked, current.listed = 0, 0
	current.asked = current
	C_AuctionHouse.SendBrowseQuery({ searchString = current.name, sorts = {}, filters = {} })
	timeout(current, function()
		none[#none + 1] = current.name .. " (no answer)"
		nextSearch()
	end)
end

local function start(ids)
	queue, found, worse, none, unjudged = {}, {}, {}, {}, nil
	for _, id in ipairs(ids) do
		queue[#queue + 1] = { id = id, name = C_Item.GetItemNameByID(id) or tostring(id) }
	end
	WC.Say("Searching the auction house for upgrades...")
	nextSearch()
end

local events = CreateFrame("Frame")
for _, e in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED",
	"AUCTION_HOUSE_BROWSE_FAILURE", "ITEM_SEARCH_RESULTS_UPDATED" }) do
	events:RegisterEvent(e)
end
events:SetScript("OnEvent", function(_, event, key)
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
	elseif current.asked == current then
		if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
			listed()
		elseif event == "AUCTION_HOUSE_BROWSE_FAILURE" then
			none[#none + 1] = current.name .. " (search failed)"
			nextSearch()
		end
	elseif event == "ITEM_SEARCH_RESULTS_UPDATED" and current.asked and key and sameKey(key, current.asked) then
		judge(current.asked)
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
