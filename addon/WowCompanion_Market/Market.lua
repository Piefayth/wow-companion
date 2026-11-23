-- Every listing of a full auction house scan, saved per house, so what sold can
-- be worked out between scans: a listing gone before it could expire was bought
-- or cancelled. Rides on whatever starts a replicate scan (Auctionator's Full
-- Scan with its Replicate Scan option on; its default summary scan hands over no
-- listings): it never asks the house for anything, it reads the list the game
-- hands over (C_AuctionHouse.GetReplicateItemInfo, as Auctionator reads it).
--
-- WowCompanionMarketDB.scans: the last KEEP per house, oldest first, each
--   { id = "<house>@<time>", house, taken, n listings, bands = { [band] =
--     its fewest seconds left, 0 to 3 }, items = { [itemID] =
--     "count,buyout,band;..." } }
--     (a listing's band is one above the bands table's: 1 short .. 4 very long)
-- The PC copies each new one for good (src/market.rs, %LOCALAPPDATA%\
-- wow-companion\market), so the game keeps only enough for one comparison.
--
-- WowCompanionMarketDB.prices[house]: what those comparisons found, over the
-- last HOURS distinct hours the house was scanned, for the charts; Evidence
-- reads the last RECENT (scans in one hour are one record, so a repeated scan
-- is not a second vote):
--   { hours = { hour, ... }, items = { [itemID] = "hour,low,each:units each:units;..." } }
-- low the lowest price each (0: none listed); each:units the units proven to
-- have left at that price: at each price, those that could not have expired
-- by the next scan, less all now listed there (any of them may be the same
-- units). Bought, or cancelled by someone else: what any of the player's
-- characters bought or cancelled is taken out, and their listings that sold
-- count as the sales they are.
-- WowCompanionMarketDB.bought[house][itemID]: the player's purchases since that
-- house's last scan, { units = commodity units (the house sells the cheapest
-- first), buyouts = { [a listing's buyout] = how many } }.
-- WowCompanionMarketDB.cancelled[house][itemID]: the player's cancels since that
-- house's last scan, { [price each] = units }.

WC.Saved("WowCompanion_Market", "WowCompanionMarketDB")

local KEEP = 2
local STEP = 2000 -- listings read per frame
local HOURS = 60
local RECENT = 20
local BUDGET = 3 -- ms a frame of working out the history

local house       -- the house open now: the player's faction, or "Neutral"
local reading     -- a scan being read or recorded
-- a scan asked for and not read yet: the list-update event fires again as the
-- list's item data loads, the same list each time, so only the first after
-- each ReplicateItems call is a scan
local asked
hooksecurefunc(C_AuctionHouse, "ReplicateItems", function() asked = true end)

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
	for hour, low, pairsText in (raw or ""):gmatch("(%d+),(%d+),([%d: ]*)") do
		hour = tonumber(hour)
		if hour >= oldest then
			local r = { hour = hour, low = tonumber(low), gone = 0, left = {} }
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
	return ("%d,%.0f,%s"):format(r.hour, r.low, table.concat(parts, " "))
end

local function record(scan, prev, done)
	local db = WowCompanionMarketDB
	db.prices = db.prices or {}
	local h = db.prices[scan.house] or { hours = {}, items = {} }
	db.prices[scan.house] = h
	local mine = db.bought and db.bought[scan.house] or {}
	if db.bought then db.bought[scan.house] = nil end
	local cancels = db.cancelled and db.cancelled[scan.house] or {}
	if db.cancelled then db.cancelled[scan.house] = nil end
	local hour = math.floor(scan.taken / 3600)
	if h.hours[#h.hours] ~= hour then h.hours[#h.hours + 1] = hour end
	while #h.hours > HOURS do table.remove(h.hours, 1) end
	local oldest = h.hours[1]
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
			local list = records(h.items[id], oldest)
			local low = lowest(scan.items[id])
			local left = prev and leftBetween(prev.items[id], scan.items[id], prev.bands, gap, mine[id], cancels[id]) or {}
			local last = list[#list]
			if not (last and last.hour == hour) and (low > 0 or next(left)) then
				last = { hour = hour, low = low, left = {} }
				list[#list + 1] = last
			end
			if last and last.hour == hour then
				last.low = low
				for each, units in pairs(left) do last.left[each] = (last.left[each] or 0) + units end
			end
			local parts = {}
			for i, r in ipairs(list) do parts[i] = written(r) end
			h.items[id] = #parts > 0 and table.concat(parts, ";") or nil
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

local function read(scan, from, total)
	local items = scan.items
	local last = math.min(from + STEP, total) - 1
	for i = from, last do
		local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(i)
		if itemID then
			local band = C_AuctionHouse.GetReplicateItemTimeLeft(i) or -1
			-- %d is a 32-bit int in the game's format: a buyout over 214,748 g overflows it
			local row = ("%d,%.0f,%d"):format(count or 0, buyout or 0, band)
			items[itemID] = items[itemID] and (items[itemID] .. ";" .. row) or row
			scan.n = scan.n + 1
		end
	end
	if last + 1 < total then
		C_Timer.After(0, function() read(scan, last + 1, total) end)
	else
		finish(scan)
	end
end

-- the player's purchases, as the game confirms them
local buyingCommodity
local buyingListing = {}
local function boughtOf(id)
	if not house then return nil end
	local db = WowCompanionMarketDB
	db.bought = db.bought or {}
	db.bought[house] = db.bought[house] or {}
	db.bought[house][id] = db.bought[house][id] or { units = 0, buyouts = {} }
	return db.bought[house][id]
end
hooksecurefunc(C_AuctionHouse, "ConfirmCommoditiesPurchase", function(id, n)
	buyingCommodity = { id = id, n = n }
end)
hooksecurefunc(C_AuctionHouse, "PlaceBid", function(auctionID, amount)
	local info = C_AuctionHouse.GetAuctionInfoByID(auctionID)
	if info and info.buyoutAmount == amount then
		buyingListing[auctionID] = { id = info.itemKey.itemID, buyout = amount }
	end
end)

-- the player's cancels, as the game confirms them (an owned auction's buyout is
-- per unit, as Auctionator's cancelling tab reads it)
local cancelling = {}
hooksecurefunc(C_AuctionHouse, "CancelAuction", function(auctionID)
	for i = 1, C_AuctionHouse.GetNumOwnedAuctions() do
		local a = C_AuctionHouse.GetOwnedAuctionInfo(i)
		if a and a.auctionID == auctionID then
			if a.buyoutAmount then
				cancelling[auctionID] = { id = a.itemKey.itemID, each = a.buyoutAmount, units = a.quantity }
			end
			return
		end
	end
end)

local f = CreateFrame("Frame")
f:RegisterEvent("AUCTION_CANCELED")
f:RegisterEvent("AUCTION_HOUSE_SHOW")
f:RegisterEvent("AUCTION_HOUSE_CLOSED")
f:RegisterEvent("REPLICATE_ITEM_LIST_UPDATE")
f:RegisterEvent("COMMODITY_PURCHASE_SUCCEEDED")
f:RegisterEvent("AUCTION_HOUSE_PURCHASE_COMPLETED")
f:SetScript("OnEvent", function(_, event, auctionID)
	if event == "COMMODITY_PURCHASE_SUCCEEDED" and buyingCommodity then
		local b = boughtOf(buyingCommodity.id)
		if b then b.units = b.units + buyingCommodity.n end
		buyingCommodity = nil
	elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" and buyingListing[auctionID] then
		local p = buyingListing[auctionID]
		buyingListing[auctionID] = nil
		local b = boughtOf(p.id)
		if b then b.buyouts[p.buyout] = (b.buyouts[p.buyout] or 0) + 1 end
	elseif event == "AUCTION_CANCELED" and cancelling[auctionID] then
		local c = cancelling[auctionID]
		cancelling[auctionID] = nil
		if house then
			local db = WowCompanionMarketDB
			db.cancelled = db.cancelled or {}
			db.cancelled[house] = db.cancelled[house] or {}
			db.cancelled[house][c.id] = db.cancelled[house][c.id] or {}
			local at = db.cancelled[house][c.id]
			at[c.each] = (at[c.each] or 0) + c.units
		end
	elseif event == "AUCTION_HOUSE_SHOW" then
		house = WC.House.Here()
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
			items = {} }
		read(reading, 0, total)
	end
end)

-- For readers in other addons (the Prices tab), who parse a scan's items
-- themselves: Latest(house) the newest scan of a house, by the names
-- Home() (the player's faction's) and Neutral() (the goblins'); Open() the
-- house open now, nil when none; Cut(house) its share of a sale.
-- Evidence(house, id): what the history says of an item, nil with none:
-- { scans (with it listed), normal (the median of their lows, the lower middle),
--   sold (the unit-weighted median price of what left, the lower middle; nil if
--   none did), gone (units), perDay (units a day) }. All estimates.
-- Demand(house, id, price): what sells at or under price, nil with no sale seen:
-- { scans, sales (scans that saw units leave), perHour (units), ahead (units
--   listed at or under it in the newest scan), age (hours since that scan) }.
-- Series(house, id): every record kept, oldest first, { hour, low, gone, left }.
-- Hours(house): the hours that house was scanned, oldest first.
WC.Market = {
	Home = function() return UnitFactionGroup("player") end,
	Neutral = function() return "Neutral" end,
	Open = function() return house end,
	Cut = WC.House.Cut,
	Latest = function(h)
		local best
		for _, s in ipairs(WowCompanionMarketDB.scans or {}) do
			if s.house == h and (not best or s.taken > best.taken) then best = s end
		end
		return best
	end,
	Evidence = function(h, id)
		local hist = WowCompanionMarketDB.prices and WowCompanionMarketDB.prices[h]
		local raw = hist and hist.items[id]
		if not raw then return nil end
		local lows, gone, at = {}, 0, {}
		local from = hist.hours[math.max(1, #hist.hours - RECENT + 1)]
		for _, r in ipairs(records(raw, from)) do
			if r.low > 0 then lows[#lows + 1] = r.low end
			gone = gone + r.gone
			for each, units in pairs(r.left) do at[each] = (at[each] or 0) + units end
		end
		if #lows == 0 then return nil end
		table.sort(lows)
		local days = (hist.hours[#hist.hours] - from) / 24
		local prices, sold, run = {}, nil, 0
		for each in pairs(at) do prices[#prices + 1] = each end
		table.sort(prices)
		for _, each in ipairs(prices) do
			run = run + at[each]
			if run * 2 >= gone then sold = each break end
		end
		return { scans = #lows, normal = lows[math.ceil(#lows / 2)], sold = sold, gone = gone,
			perDay = days > 0 and gone / days or 0 }
	end,
	Demand = function(h, id, price)
		local hist = WowCompanionMarketDB.prices and WowCompanionMarketDB.prices[h]
		local latest = WC.Market.Latest(h)
		if not (hist and hist.items[id] and latest) then return nil end
		local from = hist.hours[math.max(1, #hist.hours - RECENT + 1)]
		local units, sales = 0, 0
		for _, r in ipairs(records(hist.items[id], from)) do
			local got = 0
			for each, n in pairs(r.left) do
				if each <= price then got = got + n end
			end
			if got > 0 then units, sales = units + got, sales + 1 end
		end
		local span = hist.hours[#hist.hours] - from
		if units == 0 or span <= 0 then return nil end
		local ahead = 0
		for count, buyout in (latest.items[id] or ""):gmatch("(%d+),(%d+),") do
			count, buyout = tonumber(count), tonumber(buyout)
			if count > 0 and buyout > 0 and math.floor(buyout / count) <= price then
				ahead = ahead + count
			end
		end
		return { scans = math.min(#hist.hours, RECENT), sales = sales, perHour = units / span, ahead = ahead,
			age = (time() - latest.taken) / 3600 }
	end,
	Hours = function(h)
		local hist = WowCompanionMarketDB.prices and WowCompanionMarketDB.prices[h]
		return hist and hist.hours or {}
	end,
	Series = function(h, id)
		local hist = WowCompanionMarketDB.prices and WowCompanionMarketDB.prices[h]
		return hist and records(hist.items[id], hist.hours[1]) or {}
	end,
}
