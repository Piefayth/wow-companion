-- Every listing of a full auction house scan, saved per house, so what sold can
-- be worked out between scans: a listing gone before it could expire was bought
-- or cancelled. A scan is the player's press (WC.Market.Scan, the Counter tab's Scan
-- command): C_AuctionHouse.ReplicateItems, then the list the game hands over is read
-- (C_AuctionHouse.GetReplicateItemInfo), a slice a frame. The server allows one such
-- scan in 15 minutes across the account (measured 2026-11-23: a second one inside them,
-- from another character at another house, got no list and no error, and sat until the
-- house closed), so Scan refuses inside them (WowCompanionMarketDB.scanAsked, the last
-- ask). Only the scans Market asks for are read: a list another addon asks for raises
-- the same event as the item data of one being read, and nothing tells them apart.
--
-- WowCompanionMarketDB.scans: the last KEEP per house, oldest first, each
--   { id = "<house>@<time>", house, taken, n listings, versions = 1 (its gear
--     rows carry their bonuses; scans without it never read them), bands = { [band] =
--     its fewest seconds left, 0 to 3 }, items = { [itemID] =
--     "count,buyout,band[,bonuses];..." } }
--     (a listing's band is one above the bands table's: 1 short .. 4 very long;
--     bonuses: a weapon's or armour's bonus IDs from its link, "a:b", which on
--     Forever name its random suffix, "of the Bear" (versions share one item ID);
--     absent only when it has none)
-- The PC copies each new one for good (src/market.rs, %LOCALAPPDATA%\
-- wow-companion\market), so the game keeps only enough for one comparison.
--
-- WowCompanionMarketDB.history[house]: what those comparisons found, one record
-- per scan, never trimmed: it is the price database.
--   { times = { taken, ... }, listed = { [taken] = how many items that scan listed },
--     items = { [itemID] = "taken,low,each:units ...,eligible,stock,gap;..." } }
-- low the lowest price each (0: none listed); each:units the units proven to
-- have left at that price since the scan before: at each price, those that
-- could not have expired by this scan, less all now listed there (any of them
-- may be the same units). Bought, or cancelled by someone else: what any of the
-- player's characters bought or cancelled is taken out, and their listings that
-- sold count as the sales they are. eligible: the units the scan before listed
-- that could prove a departure (a band outlasting the gap); stock: all it
-- listed; gap: the seconds since it (0 when nothing was eligible). Which bands
-- can prove anything depends on the gap (under 2 h long and very long, about 80%
-- of listings; under 12 h very long alone, about 20%), so a rate scales each
-- pair's proven departures by stock/eligible, over the gaps that could prove any:
-- an estimate, assuming the eligible leave as the rest do.
-- Evidence and Demand read the WINDOW before the house's newest scan, measured
-- in time: an item's days covered are the time between neighbouring scans that
-- both found it listed, so a quick rescan adds almost none, and its normal price
-- weighs each low by how long it held.
-- The player's own purchases and cancels come from the trade record (Trade.lua,
-- WC.Trade.Mine), every character's, between the two scans.

WC.Saved("WowCompanion_Market", "WowCompanionMarketDB")

-- Core's gate, taken at load (Engine.lua)
local press, pressing = WC.Press, WC.Pressing
local KEEP = 2
local WINDOW = 7 * 86400 -- seconds of history that trust is measured over
local BUDGET = 3 -- ms a frame of working out the history
local READ = 6 -- ms a frame of reading a scan's listings (2,000 a frame took 23 ms, 2026-12-04)

local house       -- the house open now: the player's faction, or "Neutral"
local reading     -- a scan being read or recorded
-- how far it is, in its three stages: 1 its listings walked, 2 the gear whose links waited on the game's
-- item data settled, 3 its records worked out (record); done of of within the stage
local work
-- a scan asked for and not read yet: the list-update event fires again as the
-- list's item data loads, the same list each time, so only the first after
-- each ask is a scan
local asked, outcome
local function endScan(state, why)
	outcome = { state = state, reason = why, house = house, at = time() }
	asked, reading, work = nil, nil, nil
	if why then
		WC.Say("Market: " .. why .. ". Scan again when available.")
		WC.Send("MARKET_SCAN_STATE")
	end
end
local COOLDOWN = 15 * 60 -- the server's seconds between replicate scans, across the account

-- One listing of a scan's items: count, buyout, band (its bonuses passed over).
-- Every pattern here matches a field as "not a separator": one starting with %d+
-- is tried again at each digit of a number that fails it, which made reading the
-- history four times slower and a scan's listings seven (2026-12-02).
local LISTING = "([^,;]+),([^,;]+),([^,;]+)[^;]*"

local function lowest(raw)
	local low
	for count, buyout in (raw or ""):gmatch(LISTING) do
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
	local safe, now, eligible, stock = {}, {}, 0, 0
	local skip = {}
	for buyout, n in pairs(mine and mine.buyouts or {}) do skip[buyout] = n end
	for count, buyout, band in (old or ""):gmatch(LISTING) do
		count, buyout = tonumber(count), tonumber(buyout)
		if (skip[buyout] or 0) > 0 then
			skip[buyout] = skip[buyout] - 1
		elseif count > 0 and buyout > 0 then
			stock = stock + count
			if (bands[tonumber(band) - 1] or 0) > gap then
				local each = math.floor(buyout / count)
				safe[each] = (safe[each] or 0) + count
				eligible = eligible + count
			end
		end
	end
	for count, buyout in (new or ""):gmatch(LISTING) do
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
	return left, eligible, stock
end

-- An item's records, oldest first; with from, only those taken at or after it (the evidence reads the
-- window alone: an item's whole history, a month of Blizzard's hourly reads, made into records was
-- one item's 16 ms in the Auction catalogue's slice, tools/load_all.py, 2026-12-05)
local function records(raw, from)
	local out = {}
	for taken, low, pairsText, eligible, stock, gap in (raw or ""):gmatch("([^,;]*),([^,;]*),([^,;]*),?([^,;]*),?([^,;]*),?([^,;]*)") do
		taken, low = tonumber(taken), tonumber(low)
		if taken and low and (not from or taken >= from) then
			local r = { taken = taken, low = low, gone = 0, left = {}, held = 0, -- held: set by covered
				eligible = tonumber(eligible) or 0, stock = tonumber(stock) or 0, gap = tonumber(gap) or 0 }
			for each, units in pairsText:gmatch("([^: ]+):([^: ]+)") do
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
	return ("%d,%.0f,%s,%d,%d,%d"):format(r.taken, r.low, table.concat(parts, " "), r.eligible, r.stock, r.gap)
end

-- An item's records in the window, each with `held`: seconds to the next scan
-- when that scan found it listed too, else 0. Also the time covered and the
-- window's first scan.
-- the window's first scan: the oldest within WINDOW of the newest, and its index in hist.times
local function windowStart(hist)
	local times = hist.times
	local newest, at = times[#times], #times
	while at > 1 and times[at - 1] >= newest - WINDOW do at = at - 1 end
	return times[at], at
end
local function covered(hist, all)
	local times = hist.times
	local from, at = windowStart(hist)
	local list, total = {}, 0
	for _, r in ipairs(all) do
		if r.taken >= from then list[#list + 1] = r end
	end
	for i, r in ipairs(list) do
		while times[at] < r.taken do at = at + 1 end
		local nxt = list[i + 1]
		r.held = r.low > 0 and nxt and nxt.taken == times[at + 1] and nxt.low > 0 and nxt.taken - r.taken or 0
		total = total + r.held
	end
	return list, total, from
end

-- Blizzard's snapshots, written by the PC into Sales.lua (tools/auctions.py, api_lua):
-- WowCompanionMarketAPI.houses[house] = { scan (a scan of this file's shape, id
-- "api:<house>@<time>", api = true), history ({ times, items } as below, only the
-- records after the game's own newest when the PC wrote them) }, the houses as they
-- were within the hour, read by the game at a reload. Never saved into
-- WowCompanionMarketDB: Blizzard's data is kept 30 days at most (docs/proposals/
-- auction-api.md), the game's own scans for good, so the two stay apart and are
-- only read together, here.
-- The two are never merged into one table (copying every item's history took
-- 13 ms in one frame, 2026-12-02): a house's history is a view, its times both's
-- and an item's records joined when it is read (rawOf).
local listed = setmetatable({}, { __mode = "k" }) -- a kept scan's count of items, counted once
local views = {} -- per house: the view read, and the evidence worked out on it
local function api(h)
	return WowCompanionMarketAPI and WowCompanionMarketAPI.houses and WowCompanionMarketAPI.houses[h]
end
-- the records of raw after `after`
local function after(raw, last)
	local keep = {}
	for text in raw:gmatch("[^;]+") do
		if (tonumber(text:match("^(%d+)")) or 0) > last then keep[#keep + 1] = text end
	end
	return #keep > 0 and table.concat(keep, ";") or nil
end
local function historyOf(h)
	local own = WowCompanionMarketDB.history and WowCompanionMarketDB.history[h]
	local a = api(h)
	local extra = a and a.history and a.history.times and #a.history.times > 0 and a.history or nil
	if not (own or extra) then return nil end
	local n = own and #own.times or 0
	local v = views[h]
	if v and v.own == own and v.n == n and v.api == extra then return v end
	local last = n > 0 and own.times[n] or 0
	local times = {}
	for i = 1, n do times[i] = own.times[i] end
	for _, t in ipairs(extra and extra.times or {}) do
		if t > last then times[#times + 1] = t end
	end
	v = { own = own, n = n, api = extra, times = times, last = last, mine = own and own.items or {},
		extra = #times > n and extra.items or nil,
		whole = extra ~= nil and extra.times[1] > last, -- every record of Blizzard's is newer: no filtering
		evidence = {}, -- [id] = Evidence's answer, false for none
		series = {} } -- the item whose records were asked last: { id, all }
	views[h] = v
	return v
end
local function rawOf(v, id)
	local raw, add = v.mine[id], v.extra and v.extra[id]
	if add and not v.whole then add = after(add, v.last) end
	if not add then return raw end
	return raw and (raw .. ";" .. add) or add
end

-- A scan's records are worked out a slice a frame beside the history, and join it in one frame at the
-- end, with its time: a reader never sees the newest time with only some items' records (Sell's rows
-- moved and went as Evidence was read off a half-written history during a scan, 2026-12-06).
local function record(scan, prev, done)
	local db = WowCompanionMarketDB
	db.history = db.history or {}
	local h = db.history[scan.house] or { times = {}, items = {} }
	db.history[scan.house] = h
	local mine, cancels = WC.Trade.Mine(scan.house, prev and prev.taken or scan.taken, scan.taken)
	local staged = {} -- id -> its records with this scan's, until they join the history
	-- how many items the read listed, beside its time: the scan itself is kept only a while, and a
	-- page that lists the reads says each one's size (WC.Market.Reads)
	local n = 0
	for _ in pairs(scan.items) do n = n + 1 end
	local ids, seen = {}, {}
	for _, from in ipairs({ scan.items, prev and prev.items or {}, h.items }) do
		for id in pairs(from) do
			if not seen[id] then seen[id] = true ids[#ids + 1] = id end
		end
	end
	local gap = prev and scan.taken - prev.taken
	work.stage, work.done, work.of = 3, 0, #ids
	local function step()
		if reading ~= scan then return end
		local stop = debugprofilestop() + BUDGET
		while #ids > 0 and debugprofilestop() < stop do
			local id = ids[#ids]
			ids[#ids] = nil
			local low = lowest(scan.items[id])
			local left, eligible, stock = {}, 0, 0
			if prev then left, eligible, stock = leftBetween(prev.items[id], scan.items[id], prev.bands, gap, mine[id], cancels[id]) end
			if low > 0 or eligible > 0 then
				local r = written({ taken = scan.taken, low = low, left = left, eligible = eligible, stock = stock,
					gap = eligible > 0 and gap or 0 })
				staged[id] = h.items[id] and (h.items[id] .. ";" .. r) or r
			end
		end
		work.done = work.of - #ids
		if #ids > 0 then return C_Timer.After(0, step) end
		for id, text in pairs(staged) do h.items[id] = text end
		h.times[#h.times + 1] = scan.taken
		h.listed = h.listed or {}
		h.listed[scan.taken] = n
		done()
	end
	step()
end

-- a scan read whole: its history worked out, then the scan kept and the history's new records joined
-- in the same frame, so every reader (Latest, Evidence, the prices) moves from the last whole read to
-- this one at once, never through a part of it
local function finish(scan)
	local db = WowCompanionMarketDB
	db.scans = db.scans or {}
	local prev
	for _, s in ipairs(db.scans) do
		if s.house == scan.house and (not prev or s.taken > prev.taken) then prev = s end
	end
	record(scan, prev, function()
		scan.request = nil
		table.insert(db.scans, scan)
		local mine = 0
		for i = #db.scans, 1, -1 do
			if db.scans[i].house == scan.house then
				mine = mine + 1
				if mine > KEEP then table.remove(db.scans, i) end
			end
		end
		endScan("published")
		views[scan.house] = nil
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
-- the random suffix, "of the Bear", is named there): "bonus:bonus", nil when it has none.
local function bonusesOf(link)
	local fields = {}
	for field in ((link:match("item:([^|]+)") or "") .. ":"):gmatch("([^:]*):") do
		fields[#fields + 1] = field
	end
	local n = tonumber(fields[13]) or 0
	if n < 1 then return nil end
	local bonuses = {}
	for k = 14, 13 + n do bonuses[#bonuses + 1] = fields[k] end
	return table.concat(bonuses, ":")
end
local function withBonuses(id, row, link)
	if tonumber(link:match("item:(%d+)")) ~= id then return end
	local b = bonusesOf(link)
	return b and (row .. "," .. b) or row
end

-- Replication events can recur while links resolve. Only the current
-- acquisition may advance or publish.
local function settle(scan)
	if reading ~= scan then return end
	if work.stage == 1 then work.stage, work.of = 2, #scan.waiting end
	local left, unready = {}, {}
	for _, w in ipairs(scan.waiting) do
		-- an item's data loads once for all its listings: one look per item
		local link = not unready[w.id] and C_AuctionHouse.GetReplicateItemLink(w.i)
		if link then
			local row = withBonuses(w.id, w.row, link)
			if not row then return endScan("failed", "Invalid item link") end
			add(scan, w.id, row)
		elseif WC.ItemAsk(w.id) then
			left[#left + 1] = w
			unready[w.id] = true
		else
			return endScan("failed", "Missing item links")
		end
	end
	scan.waiting = left
	work.done = work.of - #left
	if #left > 0 then
		C_Timer.After(0.5, function() settle(scan) end)
	else
		if scan.n ~= scan.total or C_AuctionHouse.GetNumReplicateItems() ~= scan.total then
			return endScan("failed", "Incomplete listing count")
		end
		scan.waiting = nil
		finish(scan)
	end
end

-- a slice of the listings each frame, READ ms of it
local function read(scan, from, total)
	if reading ~= scan then return end
	local stop, last = debugprofilestop() + READ, from - 1
	for i = from, total - 1 do
		if debugprofilestop() > stop then break end
		last = i
		work.done = i + 1
		local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(i)
		local band = C_AuctionHouse.GetReplicateItemTimeLeft(i)
		if not (itemID and itemID > 0 and count and count > 0 and buyout and buyout >= 0 and band and scan.bands[band - 1]) then
			return endScan("failed", "Incomplete listing")
		end
		do
			-- %d is a 32-bit int in the game's format: a buyout over 214,748 g overflows it
			local row = ("%d,%.0f,%d"):format(count, buyout, band)
			local class = select(6, C_Item.GetItemInfoInstant(itemID))
			if not class then return endScan("failed", "Unknown item type") end
			if class == Enum.ItemClass.Weapon or class == Enum.ItemClass.Armor then
				local link = C_AuctionHouse.GetReplicateItemLink(i)
				if link then
					row = withBonuses(itemID, row, link)
					if not row then return endScan("failed", "Invalid item link") end
				else
					-- no link until the game has the item's data: asked for, read again
					scan.waiting[#scan.waiting + 1] = { i = i, id = itemID, row = row }
					WC.ItemAsk(itemID)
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

WC.KeptEvents("Market/Market", { "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "REPLICATE_ITEM_LIST_UPDATE" }, function(_, event)
	if event == "AUCTION_HOUSE_SHOW" then
		if asked or reading then endScan("interrupted", "House changed") end
		house = WC.House.Here()
		local map = C_Map.GetBestMapForUnit("player")
		local pos = map and C_Map.GetPlayerMapPosition(map, "player")
		if pos then
			WowCompanionMarketDB.where = WowCompanionMarketDB.where or {}
			WowCompanionMarketDB.where[house] = { map = map, x = pos.x * 100, y = pos.y * 100 }
		end
		WC.Style.RedrawHeadIndicators()
	elseif event == "AUCTION_HOUSE_CLOSED" then
		if asked or reading then endScan("interrupted", "House closed during scan") end
		house = nil
		WC.Style.RedrawHeadIndicators()
	elseif event == "REPLICATE_ITEM_LIST_UPDATE" and asked and house and not reading then
		local total = C_AuctionHouse.GetNumReplicateItems()
		if not total or total < 1 then return endScan("failed", "No confirmed listings") end
		local request = asked
		asked = nil
		local taken = time()
		local bands = {}
		for band = 0, 3 do bands[band] = (C_AuctionHouse.GetTimeLeftBandInfo(band)) end
		reading = { id = house .. "@" .. taken, house = house, taken = taken, n = 0, bands = bands,
			items = {}, waiting = {}, versions = 1, total = total }
		reading.request = request
		work = { stage = 1, done = 0, of = total }
		read(reading, 0, total)
	end
end)

-- Units a second leaving at or under a price (nil: any), from the records after
-- the window's first scan, scaled by stock/eligible as the history's note says.
local function rate(list, from, price)
	local units, seconds = 0, 0
	for _, r in ipairs(list) do
		if r.taken > from and r.eligible > 0 then
			local got = 0
			for each, n in pairs(r.left) do
				if not price or each <= price then got = got + n end
			end
			units = units + got * r.stock / r.eligible
			seconds = seconds + r.gap
		end
	end
	return seconds > 0 and units / seconds or 0
end

-- What the history says of an item, from all its records (see Evidence below)
local function evidenceOf(hist, all)
	local list, days, from = covered(hist, all)
	-- the time each low held, and the units that left at each price
	local heldAt, listed, gone, at = {}, false, 0, {}
	for _, r in ipairs(list) do
		if r.low > 0 then
			listed = true
			heldAt[r.low] = (heldAt[r.low] or 0) + r.held
		end
		-- what the window's first scan saw leave, left before the window
		if r.taken > from then
			gone = gone + r.gone
			for each, units in pairs(r.left) do at[each] = (at[each] or 0) + units end
		end
	end
	if not listed then return nil end
	local normal, sold = WC.Stats.Middle(heldAt, days), WC.Stats.Middle(at, gone)
	return { days = days / 86400, normal = normal, sold = sold, gone = gone,
		perDay = rate(list, from) * 86400 }
end

-- An item's records; each read of them keeps the item's evidence, which holds
-- until the history changes, and the view keeps the item asked last (an item's page asks its
-- records for its rows, its gaps, its chart and its preview: each a month of hourly reads made
-- into records again, up to 15 ms each, at every push and pop, 2026-12-09)
local function series(hist, id)
	local last = hist.series
	if last.id == id then return last.all end
	local all = records(rawOf(hist, id))
	if hist.evidence[id] == nil then hist.evidence[id] = #all > 0 and evidenceOf(hist, all) or false end
	last.id, last.all = id, all
	return all
end
-- an item's lowest prices each (none listed left out) of the records taken at or after from, oldest
-- first: read off the records' text, no record made
local function lows(hist, id, from)
	local out = {}
	for taken, low in (rawOf(hist, id) or ""):gmatch("(%d+),([^,;]*)[^;]*") do
		low = tonumber(low)
		if low and low > 0 and tonumber(taken) >= from then out[#out + 1] = low end
	end
	return out
end
-- an item's evidence, from the window's records alone (what evidenceOf reads)
local function evidence(hist, id)
	if hist.evidence[id] == nil then
		local list = records(rawOf(hist, id), (windowStart(hist)))
		hist.evidence[id] = #list > 0 and evidenceOf(hist, list) or false
	end
	return hist.evidence[id] or nil
end

-- For readers (the Prices tab, Bags' auction plan, the scan errands), who parse a
-- scan's items themselves (LISTING: one listing's count, buyout and band, for
-- gmatch): Latest(house) the newest scan of a house, by the names
-- Home() (the player's faction's) and Neutral() (the goblins'); Open() the
-- house open now, nil when none; Cut(house) its share of a sale; Where(house)
-- where the player last opened it, { map, x, y } (0-100), nil before.
-- MIN_DAYS: the days covered before an item's prices are trusted.
-- Evidence(house, id): what the history says of an item, nil with none (one table
-- an item until the history changes: read it, never write it):
-- { days (covered), normal (the low it was listed at for the middle of that
--   time, the lower middle), sold (the unit-weighted median price of what left,
--   the lower middle; nil if none did), gone (units proven), perDay (units a day,
--   estimated, see rate) }.
--   All estimates.
-- Demand(house, id, price): what sells at or under price, nil with no sale seen:
-- { days (covered), sales (scans that saw units leave), perHour (units, estimated), ahead
--   (units listed at or under it in the newest scan), age (hours since that scan) }.
-- Series(house, id): every record kept, oldest first, { taken, low, gone, left } (read them, never
--   write them: the item asked last is kept).
-- Lows(house, id, from): the lowest price each of every record taken at or after from (none
--   listed left out), oldest first: a month of an item's reads without their records made.
-- Times(house): when that house was scanned, oldest first.
-- Items(house): every item the house has history of, a list.
-- Scans(house): the scans of it still kept (KEEP), oldest first.
-- Each reads Blizzard's snapshots with the game's scans (historyOf): Latest(house, own)
-- the game's alone with own.
-- A seed lives only in its snapshot, bound to the reducer contract digest.
local CATALOGUE_FORMAT = "dc4cb2f526b17ad112917befea764cb850503c593aebcd71d453ef72358baa2d"
WC.Market = {
	MIN_DAYS = 1,
	LISTING = LISTING,
	Bonuses = bonusesOf,
	-- an item's version, the one definition: its link's bonus IDs ("" with none), as the reads key their
	-- listings; exact and local, nothing asked of the game (an item key's isEquipment was nil for an item
	-- not yet cached, which left it unpriced, 2026-12-06)
	Version = function(link) return bonusesOf(link) or "" end,
	-- whether a press may scan now: true | false, why in a word (the server's wait with what is left
	-- of it, "Wait 14:32"); the page asks it for its row and Scan asks it first, so the two cannot disagree
	CanScan = function()
		if not house then return false, "Not here" end
		if reading or asked then return false, "Reading" end
		local wait = math.ceil(WC.Market.ScanWait())
		if wait > 0 then return false, ("Wait %d:%02d"):format(math.floor(wait / 60), wait % 60) end
		return true
	end,
	-- a scan of the house open now, the player's press: true, or nil and why not
	Scan = function()
		-- the player's press, or nothing (Core's gate)
		if not pressing() then return nil, "Press" end
		local ok, why = WC.Market.CanScan()
		if not ok then return nil, why end
		local request = {}
		asked = request
		C_Timer.After(COOLDOWN, function()
			if asked == request then endScan("failed", "No replication response")
			elseif reading and reading.request == request then endScan("failed", "Incomplete scan") end
		end)
		WowCompanionMarketDB.scanAsked = time()
		-- the ask recorded as it is made (HouseLog.lua)
		WC.HouseLog.Wrap(C_AuctionHouse).ReplicateItems()
		return true
	end,
	-- seconds until the server allows the next scan (0: now)
	ScanWait = function()
		local last = WowCompanionMarketDB.scanAsked
		return last and math.max(0, last + COOLDOWN - time()) or 0
	end,
	-- the scan being read: done, of, stage, stages (work's); asked and not answered yet: 0, nil; nil when none
	ScanState = function()
		if asked then return { state = "requested", house = house } end
		if work then return { state = ({ "receiving", "resolving", "validating" })[work.stage], house = house } end
		return outcome
	end,
	Reading = function()
		if reading then return work.done, work.of, work.stage, 3 end
		if asked then return 0, nil end
	end,
	Home = function() return UnitFactionGroup("player") end,
	Neutral = function() return "Neutral" end,
	Open = function() return house end,
	Where = function(h) return WowCompanionMarketDB.where and WowCompanionMarketDB.where[h] end,
	Cut = WC.House.Cut,
	-- own: the game's scans only (a scan errand asks for one taken in the game)
	Latest = function(h, own)
		local best = not own and api(h) and api(h).scan or nil
		for _, s in ipairs(WowCompanionMarketDB.scans or {}) do
			if s.house == h and (not best or s.taken > best.taken) then best = s end
		end
		return best
	end,
	-- A seed lives only in its snapshot. A local scan never inherits its listings.
	CatalogueView = historyOf,
	CatalogueSeed = function(h, scan)
		local a = api(h)
		if a and a.scan == scan and a.catalogue and a.catalogue.format == CATALOGUE_FORMAT then return a.catalogue end
	end,
	CatalogueBlock = function(h, bytes)
		local a = api(h)
		local e = C_EncodingUtil
		local raw = e.DecompressString(e.DecodeBase64(bytes), Enum.CompressionMethod.Zlib)
		local view = historyOf(h)
		local seed = a.catalogue
		if seed.view ~= view or seed.valid == nil then
			local times = view and view.times or {}
			seed.view, seed.valid = view, #times == #seed.times
			for i=1,#times do if seed.times[i] ~= times[i] then seed.valid=false; break end end
		end
		local rows = {}
		for line in raw:gmatch("[^\n]+") do
			local id, up, low, normal, rate, days, sold, gone, witness =
				line:match("^(%d+)\t(%d+)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t(.*)$")
			id = assert(tonumber(id))
			local nNormal, nRate, nDays, nSold, nGone = tonumber(normal), tonumber(rate), tonumber(days), tonumber(sold), tonumber(gone)
			local verified = seed.valid and (view and view.mine[id] or "") == witness
			if verified and view and view.evidence[id] == nil then
				if nDays then
					view.evidence[id] = { days = nDays, normal = nNormal, sold = nSold, gone = nGone, perDay = nRate }
				else
					view.evidence[id] = false
				end
			end
			rows[#rows+1] = {id=id, up=tonumber(up), low=tonumber(low), normal=nNormal, perDay=nRate, verified=verified}
		end
		return rows
	end,
	Evidence = function(h, id)
		local hist = historyOf(h)
		if not hist then return nil end
		return evidence(hist, id)
	end,
	Demand = function(h, id, price)
		local hist = historyOf(h)
		local latest = WC.Market.Latest(h)
		local raw = hist and rawOf(hist, id)
		if not (raw and latest) then return nil end
		local list, days, from = covered(hist, records(raw, (windowStart(hist))))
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
		local perHour = rate(list, from, price) * 3600
		if units == 0 or perHour <= 0 then return nil end
		local ahead = 0
		for count, buyout in (latest.items[id] or ""):gmatch(LISTING) do
			count, buyout = tonumber(count), tonumber(buyout)
			if count > 0 and buyout > 0 and math.floor(buyout / count) <= price then
				ahead = ahead + count
			end
		end
		return { days = days / 86400, sales = sales, perHour = perHour, ahead = ahead,
			age = (time() - latest.taken) / 3600 }
	end,
	Scans = function(h)
		local out = {}
		for _, s in ipairs(WowCompanionMarketDB.scans or {}) do
			if s.house == h then out[#out + 1] = s end
		end
		if api(h) and api(h).scan then out[#out + 1] = api(h).scan end
		table.sort(out, function(a, b) return a.taken < b.taken end)
		return out
	end,
	-- every read of a house there is a record of, newest first: { taken, hourly (Blizzard's
	-- snapshot, else a scan made in the game), items (how many items it listed; nil for a scan
	-- recorded before the history kept counts) }: every scan the game's history holds, and every
	-- hourly read the PC still keeps (its `reads`: times and sizes of the kept month, though their
	-- prices reach the game only for the newest two days, tools/auctions.py)
	Reads = function(h)
		local out, at = {}, {}
		local hist = historyOf(h)
		local own = hist and hist.own and hist.own.listed or {}
		for i = 1, hist and hist.n or 0 do
			local t = hist.times[i]
			at[t] = { taken = t, hourly = false, items = own[t] }
			out[#out + 1] = at[t]
		end
		for t, n in pairs(api(h) and api(h).reads or {}) do
			if not at[t] then
				at[t] = { taken = t, hourly = true, items = n }
				out[#out + 1] = at[t]
			end
		end
		for _, s in ipairs(WC.Market.Scans(h)) do
			local r = at[s.taken]
			if not r then
				r = { taken = s.taken, hourly = s.api == true }
				at[s.taken], out[#out + 1] = r, r
			end
			if not listed[s] then
				local n = 0
				for _ in pairs(s.items) do n = n + 1 end
				listed[s] = n
			end
			r.items = r.items or listed[s]
		end
		table.sort(out, function(a, b) return a.taken > b.taken end)
		return out
	end,
	Times = function(h)
		local hist = historyOf(h)
		return hist and hist.times or {}
	end,
	HasItem = function(h, id)
		local hist = historyOf(h)
		return hist and (hist.mine[id] or hist.extra and hist.extra[id]) ~= nil
	end,
	Items = function(h)
		local hist, out = historyOf(h), {}
		if not hist then return out end
		for id in pairs(hist.mine) do out[#out + 1] = id end
		for id in pairs(hist.extra or {}) do
			if not hist.mine[id] then out[#out + 1] = id end
		end
		return out
	end,
	Series = function(h, id)
		local hist = historyOf(h)
		return hist and series(hist, id) or {}
	end,
	Lows = function(h, id, from)
		local hist = historyOf(h)
		return hist and lows(hist, id, from) or {}
	end,
}

-- the Scan press (the Counter tab's, an agent's offered `/run WCMarketScan()`): scans, or says why not
function WCMarketScan()
	press("WCMarketScan", function()
		local ok, why = WC.Market.Scan()
		if not ok then WC.Say(("Scan: %s."):format(why)) end
	end)
end

-- Auction house indicator in every tab's header band (Core's Style.HeadIndicator): the house the
-- pages are about by its banner (the house open, else the player's faction's; the goblins' its coin),
-- lit while at a house
local BANNER = { Horde = [[Interface\Icons\INV_BannerPVP_01]], Alliance = [[Interface\Icons\INV_BannerPVP_02]],
	Neutral = [[Interface\Icons\INV_Misc_Coin_02]] }
if WC.Style and WC.Style.HeadIndicator then
	WC.Style.HeadIndicator({ key = "house", order = 1, icon = function() return BANNER[WC.Market.Open() or WC.Market.Home()] end,
		state = function() return WC.Market.Open() ~= nil end })
end
