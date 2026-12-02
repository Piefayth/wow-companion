-- Every listing of a full auction house scan, saved per house, so what sold can
-- be worked out between scans: a listing gone before it could expire was bought
-- or cancelled. Rides on whatever starts a replicate scan (Auctionator's Full
-- Scan with its Replicate Scan option on; its default summary scan hands over no
-- listings): it never asks the house for anything, it reads the list the game
-- hands over (C_AuctionHouse.GetReplicateItemInfo, as Auctionator reads it).
--
-- WowCompanionMarketDB.scans: the last KEEP per house, oldest first, each
--   { id = "<house>@<time>", house, taken, n listings, versions = 1 (its gear
--     rows carry their bonuses; scans without it never read them), bands = { [band] =
--     its fewest seconds left, 0 to 3 }, items = { [itemID] =
--     "count,buyout,band[,bonuses];..." } }
--     (a listing's band is one above the bands table's: 1 short .. 4 very long;
--     bonuses: a weapon's or armour's bonus IDs from its link, "a:b", which on
--     Forever name its random suffix, "of the Bear" (versions share one item ID);
--     absent when it has none, or when the house closed before the game loaded
--     the item's link, those counted in `unlinked`)
-- The PC copies each new one for good (src/market.rs, %LOCALAPPDATA%\
-- wow-companion\market), so the game keeps only enough for one comparison.
--
-- WowCompanionMarketDB.history[house]: what those comparisons found, one record
-- per scan, never trimmed: it is the price database.
--   { times = { taken, ... }, items = { [itemID] = "taken,low,each:units each:units;..." } }
-- low the lowest price each (0: none listed); each:units the units proven to
-- have left at that price since the scan before: at each price, those that
-- could not have expired by this scan, less all now listed there (any of them
-- may be the same units). Bought, or cancelled by someone else: what any of the
-- player's characters bought or cancelled is taken out, and their listings that
-- sold count as the sales they are.
-- Evidence and Demand read the WINDOW before the house's newest scan, measured
-- in time: an item's days covered are the time between neighbouring scans that
-- both found it listed, so a quick rescan adds almost none, and its normal price
-- weighs each low by how long it held.
-- The player's own purchases and cancels come from the trade record (Trade.lua,
-- WC.Trade.Mine), every character's, between the two scans.

WC.Saved("WowCompanion_Market", "WowCompanionMarketDB")

local KEEP = 2
local STEP = 2000 -- listings read per frame
local WINDOW = 7 * 86400 -- seconds of history that trust is measured over
local BUDGET = 3 -- ms a frame of working out the history

local house       -- the house open now: the player's faction, or "Neutral"
local reading     -- a scan being read or recorded
-- a scan asked for and not read yet: the list-update event fires again as the
-- list's item data loads, the same list each time, so only the first after
-- each ReplicateItems call is a scan
local asked
hooksecurefunc(C_AuctionHouse, "ReplicateItems", function() asked = true end) -- rules: ok scans asked through it are still answered (archived today)

local function lowest(raw)
	local low
	for count, buyout in (raw or ""):gmatch("(%d+),(%d+),") do
		count, buyout = tonumber(count), tonumber(buyout)
		if count > 0 and buyout > 0 then
			local each = math.floor(buyout / count)
			if not low or each < low then low = each end
		end
	end
	return low or 0
end

-- The units proven to have left between two listing strings, by price each.
local function leftBetween(old, new, bands, gap, mine, cancelled)
	local safe, now = {}, {}
	local skip = {}
	for buyout, n in pairs(mine and mine.buyouts or {}) do skip[buyout] = n end
	for count, buyout, band in (old or ""):gmatch("(%d+),(%d+),(%-?%d+)") do
		count, buyout = tonumber(count), tonumber(buyout)
		if (skip[buyout] or 0) > 0 then
			skip[buyout] = skip[buyout] - 1
		elseif count > 0 and buyout > 0 and (bands[tonumber(band) - 1] or 0) > gap then
			local each = math.floor(buyout / count)
			safe[each] = (safe[each] or 0) + count
		end
	end
	for count, buyout in (new or ""):gmatch("(%d+),(%d+),") do
		count, buyout = tonumber(count), tonumber(buyout)
		if count > 0 and buyout > 0 then
			local each = math.floor(buyout / count)
			now[each] = (now[each] or 0) + count
		end
	end
	local prices, left = {}, {}
	for each, units in pairs(safe) do
		local stayed = (now[each] or 0) + (cancelled and cancelled[each] or 0)
		if units > stayed then
			left[each] = units - stayed
			prices[#prices + 1] = each
		end
	end
	table.sort(prices)
	local bought = mine and mine.units or 0
	for _, each in ipairs(prices) do
		local take = math.min(bought, left[each])
		bought = bought - take
		left[each] = left[each] > take and left[each] - take or nil
	end
	return left
end

local function records(raw, oldest)
	local out = {}
	for taken, low, pairsText in (raw or ""):gmatch("(%d+),(%d+),([%d: ]*)") do
		taken = tonumber(taken)
		if taken >= oldest then
			local r = { taken = taken, low = tonumber(low), gone = 0, left = {} }
			for each, units in pairsText:gmatch("(%d+):(%d+)") do
				units = tonumber(units)
				r.left[tonumber(each)] = units
				r.gone = r.gone + units
			end
			out[#out + 1] = r
		end
	end
	return out
end

local function written(r)
	local parts = {}
	for each, units in pairs(r.left) do parts[#parts + 1] = ("%.0f:%d"):format(each, units) end
	return ("%d,%.0f,%s"):format(r.taken, r.low, table.concat(parts, " "))
end

-- An item's records in the window, each with `held`: seconds to the next scan
-- when that scan found it listed too, else 0. Also the time covered, the
-- window's first scan, and the seconds from it to the newest.
local function covered(hist, id)
	local times = hist.times
	local newest, at = times[#times], #times
	while at > 1 and times[at - 1] >= newest - WINDOW do at = at - 1 end
	local from = times[at]
	local list, total = records(hist.items[id], from), 0
	for i, r in ipairs(list) do
		while times[at] < r.taken do at = at + 1 end
		local nxt = list[i + 1]
		r.held = r.low > 0 and nxt and nxt.taken == times[at + 1] and nxt.low > 0 and nxt.taken - r.taken or 0
		total = total + r.held
	end
	return list, total, from, newest - from
end

local function record(scan, prev, done)
	local db = WowCompanionMarketDB
	db.history = db.history or {}
	local h = db.history[scan.house] or { times = {}, items = {} }
	db.history[scan.house] = h
	local mine, cancels = WC.Trade.Mine(scan.house, prev and prev.taken or scan.taken, scan.taken)
	h.times[#h.times + 1] = scan.taken
	local ids, seen = {}, {}
	for _, from in ipairs({ scan.items, prev and prev.items or {}, h.items }) do
		for id in pairs(from) do
			if not seen[id] then seen[id] = true ids[#ids + 1] = id end
		end
	end
	local gap = prev and scan.taken - prev.taken
	local function work()
		local stop = debugprofilestop() + BUDGET
		while #ids > 0 and debugprofilestop() < stop do
			local id = ids[#ids]
			ids[#ids] = nil
			local low = lowest(scan.items[id])
			local left = prev and leftBetween(prev.items[id], scan.items[id], prev.bands, gap, mine[id], cancels[id]) or {}
			if low > 0 or next(left) then
				local r = written({ taken = scan.taken, low = low, left = left })
				h.items[id] = h.items[id] and (h.items[id] .. ";" .. r) or r
			end
		end
		if #ids > 0 then C_Timer.After(0, work) else done() end
	end
	work()
end

local function finish(scan)
	local db = WowCompanionMarketDB
	db.scans = db.scans or {}
	local prev
	for _, s in ipairs(db.scans) do
		if s.house == scan.house and (not prev or s.taken > prev.taken) then prev = s end
	end
	table.insert(db.scans, scan)
	local mine = 0
	for i = #db.scans, 1, -1 do
		if db.scans[i].house == scan.house then
			mine = mine + 1
			if mine > KEEP then table.remove(db.scans, i) end
		end
	end
	record(scan, prev, function()
		reading = nil
		WC.Say(("Market: saved %d listings at %s."):format(scan.n, scan.house))
		WC.Send("MARKET_SCAN", scan)
	end)
end

local function add(scan, itemID, row)
	local items = scan.items
	items[itemID] = items[itemID] and (items[itemID] .. ";" .. row) or row
	scan.n = scan.n + 1
end

-- A gear version on Forever is its bonus IDs, the link's 14th field on
-- (item:id:enchant:gem1-4:suffix:unique:level:spec:modifiers:context:count:bonus...;
-- Auctionator reads its "of the Bear" there too): kept as "bonus:bonus", none
-- when it has none.
local function withBonuses(row, link)
	local fields = {}
	for field in ((link:match("item:([^|]+)") or "") .. ":"):gmatch("([^:]*):") do
		fields[#fields + 1] = field
	end
	local n = tonumber(fields[13]) or 0
	if n < 1 then return row end
	local bonuses = {}
	for k = 14, 13 + n do bonuses[#bonuses + 1] = fields[k] end
	return row .. "," .. table.concat(bonuses, ":")
end

-- The gear whose links waited on the game's item data: read again every half
-- second, its data asked for again, until each has its link, the game says its
-- data cannot load (ITEM_DATA_LOAD_RESULT), or the house closes (then kept
-- without, counted in `unlinked`).
local unloadable = {}
local function settle(scan)
	local left, unready = {}, {}
	for _, w in ipairs(scan.waiting) do
		-- an item's data loads once for all its listings: one look per item
		local link = house and not unready[w.id] and C_AuctionHouse.GetReplicateItemLink(w.i)
		if link then
			add(scan, w.id, withBonuses(w.row, link))
		elseif house and not unloadable[w.id] then
			left[#left + 1] = w
			if not unready[w.id] then
				unready[w.id] = true
				C_Item.RequestLoadItemDataByID(w.id)
			end
		else
			add(scan, w.id, w.row)
			scan.unlinked = (scan.unlinked or 0) + 1
		end
	end
	scan.waiting = left
	if #left > 0 then
		C_Timer.After(0.5, function() settle(scan) end)
	else
		scan.waiting = nil
		unloadable = {}
		finish(scan)
	end
end

local function read(scan, from, total)
	local last = math.min(from + STEP, total) - 1
	for i = from, last do
		local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(i)
		if itemID then
			local band = C_AuctionHouse.GetReplicateItemTimeLeft(i) or -1
			-- %d is a 32-bit int in the game's format: a buyout over 214,748 g overflows it
			local row = ("%d,%.0f,%d"):format(count or 0, buyout or 0, band)
			local class = select(6, C_Item.GetItemInfoInstant(itemID))
			if class == Enum.ItemClass.Weapon or class == Enum.ItemClass.Armor then
				local link = C_AuctionHouse.GetReplicateItemLink(i)
				if link then
					row = withBonuses(row, link)
				else
					-- no link until the game has the item's data: asked for, read again
					scan.waiting[#scan.waiting + 1] = { i = i, id = itemID, row = row }
					C_Item.RequestLoadItemDataByID(itemID)
					row = nil
				end
			end
			if row then add(scan, itemID, row) end
		end
	end
	if last + 1 < total then
		C_Timer.After(0, function() read(scan, last + 1, total) end)
	else
		settle(scan)
	end
end

local f = CreateFrame("Frame")
f:RegisterEvent("AUCTION_HOUSE_SHOW")
f:RegisterEvent("AUCTION_HOUSE_CLOSED")
f:RegisterEvent("REPLICATE_ITEM_LIST_UPDATE")
f:RegisterEvent("ITEM_DATA_LOAD_RESULT")
f:SetScript("OnEvent", function(_, event, itemID, success)
	if event == "ITEM_DATA_LOAD_RESULT" then
		if not success then unloadable[itemID] = true end
	elseif event == "AUCTION_HOUSE_SHOW" then
		house = WC.House.Here()
		local map = C_Map.GetBestMapForUnit("player")
		local pos = map and C_Map.GetPlayerMapPosition(map, "player")
		if pos then
			WowCompanionMarketDB.where = WowCompanionMarketDB.where or {}
			WowCompanionMarketDB.where[house] = { map = map, x = pos.x * 100, y = pos.y * 100 }
		end
	elseif event == "AUCTION_HOUSE_CLOSED" then
		house = nil
	elseif event == "REPLICATE_ITEM_LIST_UPDATE" and asked and house and not reading then
		local total = C_AuctionHouse.GetNumReplicateItems()
		if not total or total < 1 then return end
		asked = nil
		local taken = time()
		local bands = {}
		for band = 0, 3 do bands[band] = (C_AuctionHouse.GetTimeLeftBandInfo(band)) end
		reading = { id = house .. "@" .. taken, house = house, taken = taken, n = 0, bands = bands,
			items = {}, waiting = {}, versions = 1 }
		read(reading, 0, total)
	end
end)

-- For readers (the Prices tab, Bags' auction plan, the scan errands), who parse a
-- scan's items themselves: Latest(house) the newest scan of a house, by the names
-- Home() (the player's faction's) and Neutral() (the goblins'); Open() the
-- house open now, nil when none; Cut(house) its share of a sale; Where(house)
-- where the player last opened it, { map, x, y } (0-100), nil before.
-- MIN_DAYS: the days covered before an item's prices are trusted.
-- Evidence(house, id): what the history says of an item, nil with none:
-- { days (covered), normal (the low it was listed at for the middle of that
--   time, the lower middle), sold (the unit-weighted median price of what left,
--   the lower middle; nil if none did), gone (units), perDay (units a day) }.
--   All estimates.
-- Demand(house, id, price): what sells at or under price, nil with no sale seen:
-- { days (covered), sales (scans that saw units leave), perHour (units), ahead
--   (units listed at or under it in the newest scan), age (hours since that scan) }.
-- Series(house, id): every record kept, oldest first, { taken, low, gone, left }.
-- Times(house): when that house was scanned, oldest first.
-- Scans(house): the scans of it still kept (KEEP), oldest first.
WC.Market = {
	MIN_DAYS = 1,
	Home = function() return UnitFactionGroup("player") end,
	Neutral = function() return "Neutral" end,
	Open = function() return house end,
	Where = function(h) return WowCompanionMarketDB.where and WowCompanionMarketDB.where[h] end,
	Cut = WC.House.Cut,
	Latest = function(h)
		local best
		for _, s in ipairs(WowCompanionMarketDB.scans or {}) do
			if s.house == h and (not best or s.taken > best.taken) then best = s end
		end
		return best
	end,
	Evidence = function(h, id)
		local hist = WowCompanionMarketDB.history and WowCompanionMarketDB.history[h]
		if not (hist and hist.items[id]) then return nil end
		local list, days, from, seconds = covered(hist, id)
		local lows, gone, at = {}, 0, {}
		for _, r in ipairs(list) do
			if r.low > 0 then lows[#lows + 1] = r end
			-- what the window's first scan saw leave, left before the window
			if r.taken > from then
				gone = gone + r.gone
				for each, units in pairs(r.left) do at[each] = (at[each] or 0) + units end
			end
		end
		if #lows == 0 then return nil end
		table.sort(lows, function(a, b) return a.low < b.low end)
		local normal, held = nil, 0
		for _, r in ipairs(lows) do
			held = held + r.held
			if held * 2 >= days then normal = r.low break end
		end
		local prices, sold, run = {}, nil, 0
		for each in pairs(at) do prices[#prices + 1] = each end
		table.sort(prices)
		for _, each in ipairs(prices) do
			run = run + at[each]
			if run * 2 >= gone then sold = each break end
		end
		return { days = days / 86400, normal = normal, sold = sold, gone = gone,
			perDay = seconds > 0 and gone / (seconds / 86400) or 0 }
	end,
	Demand = function(h, id, price)
		local hist = WowCompanionMarketDB.history and WowCompanionMarketDB.history[h]
		local latest = WC.Market.Latest(h)
		if not (hist and hist.items[id] and latest) then return nil end
		local list, days, from, seconds = covered(hist, id)
		local units, sales = 0, 0
		for _, r in ipairs(list) do
			if r.taken > from then
				local got = 0
				for each, n in pairs(r.left) do
					if each <= price then got = got + n end
				end
				if got > 0 then units, sales = units + got, sales + 1 end
			end
		end
		if units == 0 or seconds <= 0 then return nil end
		local ahead = 0
		for count, buyout in (latest.items[id] or ""):gmatch("(%d+),(%d+),") do
			count, buyout = tonumber(count), tonumber(buyout)
			if count > 0 and buyout > 0 and math.floor(buyout / count) <= price then
				ahead = ahead + count
			end
		end
		return { days = days / 86400, sales = sales, perHour = units / (seconds / 3600), ahead = ahead,
			age = (time() - latest.taken) / 3600 }
	end,
	Scans = function(h)
		local out = {}
		for _, s in ipairs(WowCompanionMarketDB.scans or {}) do
			if s.house == h then out[#out + 1] = s end
		end
		table.sort(out, function(a, b) return a.taken < b.taken end)
		return out
	end,
	Times = function(h)
		local hist = WowCompanionMarketDB.history and WowCompanionMarketDB.history[h]
		return hist and hist.times or {}
	end,
	Series = function(h, id)
		local hist = WowCompanionMarketDB.history and WowCompanionMarketDB.history[h]
		return hist and records(hist.items[id], 0) or {}
	end,
}

