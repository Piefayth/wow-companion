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
-- Each scan keeps its headers and pages of count,buyout,band[,bonuses] listings.
-- History pages keep taken,low,each:units ...,eligible,stock,gap records.
-- Both retain the original semicolon-separated strings, including every gear version.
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

WC.Saved("WowCompanion_Market", "WowCompanionMarketDB")

-- Core's gate, taken at load (Engine.lua)
local press, pressing = WC.Press, WC.Pressing
local KEEP = 2
local WINDOW = 7 * 86400 -- seconds of history that trust is measured over
local BUDGET = 3 -- ms a frame of working out the history
local READ = 6 -- ms a frame of reading a scan's listings (2,000 a frame took 23 ms, 2026-12-04)

local session = WC.Kept("Market/Market")
local function endScan(state, why)
	session.outcome = { state = state, reason = why, house = session.house, at = time() }
	session.work = nil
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
-- one item's 16 ms in the Auction catalogue's slice, wowsim load-all, 2026-12-05)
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

-- Blizzard's snapshots, written by the PC into Sales.lua (src/auctions.rs, api_lua_with_payload):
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
-- One directory and one decoded page per open store. Only the encoded arrays
-- belong to SavedVariables. Lua 5.1 pairs does not follow __index.
local function inflate(bytes)
	local e = C_EncodingUtil
	return assert(e.DecompressString(e.DecodeBase64(bytes), Enum.CompressionMethod.Zlib))
end
local function encode(raw)
	local e = C_EncodingUtil
	local bytes = e.EncodeBase64(e.CompressString(raw, Enum.CompressionMethod.Zlib))
	assert(inflate(bytes) == raw, "Market page verification failed")
	return bytes
end
local function writer()
	local store = { pages = {}, directory = {} }
	local lines, ids, size = {}, {}, 0
	local function flush()
		if size == 0 then return end
		local i = #store.pages + 1
		store.pages[i], store.directory[i] = encode(table.concat(lines)), encode(table.concat(ids, ","))
		lines, ids, size = {}, {}, 0
	end
	return function(id, value)
		if not id then flush() return store end
		assert(type(id) == "number" and id > 0 and id == math.floor(id) and not value:find("\n"))
		local row = id .. "\t" .. value .. "\n"
		if size + #row > 48000 then flush() end
		size = size + #row
		lines[#lines + 1], ids[#ids + 1] = row, id
	end
end
local function open(store)
	if not store or not store.pages or getmetatable(store) then return store end
	local ids, index, first = {}, {}, {}
	assert(#store.pages == #store.directory)
	for i, bytes in ipairs(store.directory) do
		first[i] = #ids + 1
		local names = inflate(bytes)
		for name in names:gmatch("[^,]+") do
			local id = assert(tonumber(name))
			assert(id > 0 and not index[id])
			ids[#ids + 1], index[id] = id, i
		end
		assert(#ids >= first[i] and table.concat(ids, ",", first[i]) == names)
	end
	first[#store.pages + 1] = #ids + 1
	local page, rows
	return setmetatable(store, { __index = function(t, id)
		if id == "ids" then return ids end
		local i = index[id]
		if not i then return end
		if page ~= i then
			local raw, nextRows, at = inflate(t.pages[i]), {}, first[i]
			for key, value in raw:gmatch("([^\t\n]+)\t([^\n]*)\n") do
				local k = assert(tonumber(key))
				assert(k == ids[at])
				nextRows[k], at = value, at + 1
			end
			assert(at == first[i + 1] and raw:sub(-1) == "\n")
			page, rows = i, nextRows
		end
		return rows[id]
	end })
end
local function itemIDs(items)
	if items.ids then return items.ids end
	local ids = {}
	for id in pairs(items) do ids[#ids + 1] = id end
	table.sort(ids)
	return ids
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
	v = { own = own, n = n, api = extra, times = times, last = last, mine = own and open(own.items) or {},
		extra = #times > n and open(extra.items) or nil,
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
	local work = session.work
	local db = WowCompanionMarketDB
	db.history = db.history or {}
	local h = db.history[scan.house] or { times = {}, items = {} }
	local mine, cancels = {}, {}
	if session.ownTrades then mine, cancels = session.ownTrades(scan.house, prev and prev.taken or scan.taken, scan.taken) end
	local old, before = open(h.items), prev and open(prev.items) or {}
	local history, listings = writer(), writer()
	local ids, seen, n = {}, {}, 0
	for _, from in ipairs({ scan.items, before, old }) do
		for _, id in ipairs(itemIDs(from)) do
			if not seen[id] then seen[id] = true ids[#ids + 1] = id end
		end
	end
	table.sort(ids)
	local gap = prev and scan.taken - prev.taken
	work.stage, work.done, work.of = 3, 0, #ids
	local function advance()
		local stop = debugprofilestop() + BUDGET
		while work.done < #ids and debugprofilestop() < stop do
			work.done = work.done + 1
			local id = ids[work.done]
			local text = old[id]
			if scan.items[id] then listings(id, scan.items[id]) n = n + 1 end
			local low = lowest(scan.items[id])
			local left, eligible, stock = {}, 0, 0
			if prev then left, eligible, stock = leftBetween(before[id], scan.items[id], prev.bands, gap, mine[id], cancels[id]) end
			if low > 0 or eligible > 0 then
				local r = written({ taken = scan.taken, low = low, left = left, eligible = eligible, stock = stock,
					gap = eligible > 0 and gap or 0 })
				text = text and (text .. ";" .. r) or r
			end
			if text then history(id, text) end
		end
		if work.done < #ids then return false end
		local rows, records = listings(), history()
		scan.items, h.items = rows, records
		db.history[scan.house] = h
		h.times[#h.times + 1] = scan.taken
		h.listed = h.listed or {}
		h.listed[scan.taken] = n
		return true
	end
	local function step()
		if session.work ~= work then return end
		local ok, ready = pcall(advance)
		if not ok then return endScan("failed", "Could not verify market pages") end
		if ready then done() else C_Timer.After(0, step) end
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
		table.insert(db.scans, scan)
		if db.catalogues then db.catalogues[scan.house] = nil end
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

-- Each frame reads client data that can become unavailable between calls.
local function decode(work, fn, ...)
	if session.work ~= work then return end
	local ok, err = pcall(fn, work, ...)
	if not ok then
		if session.work ~= work then error(err) end
		endScan("failed", "Could not read auction listings")
	end
end

local function settle(work, scan)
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
		C_Timer.After(0.5, function() decode(work, settle, scan) end)
	else
		if scan.n ~= scan.total or C_AuctionHouse.GetNumReplicateItems() ~= scan.total then
			return endScan("failed", "Incomplete listing count")
		end
		scan.waiting = nil
		finish(scan)
	end
end

-- a slice of the listings each frame, READ ms of it
local function read(work, scan, from)
	local total = scan.total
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
		C_Timer.After(0, function() decode(work, read, scan, last + 1) end)
	else
		settle(work, scan)
	end
end

local function receive(work)
	local house = session.house
	local total = C_AuctionHouse.GetNumReplicateItems()
	if not total or total < 1 then return endScan("failed", "No confirmed listings") end
	local taken, bands = time(), {}
	for band = 0, 3 do bands[band] = (C_AuctionHouse.GetTimeLeftBandInfo(band)) end
	local scan = { id = house .. "@" .. taken, house = house, taken = taken, n = 0, bands = bands,
		items = {}, waiting = {}, versions = 1, total = total }
	work.stage, work.done, work.of = 1, 0, total
	-- Only local processing has a deadline. A silent send still owns the queue.
	C_Timer.After(COOLDOWN, function()
		if session.work == work then endScan("failed", "Incomplete scan") end
	end)
	read(work, scan, 0)
end

-- A failed conversion leaves every original payload intact. A scan that
-- finishes during conversion has already published its own replacement.
local function compact()
	local db = WowCompanionMarketDB
	db.quick, db.prices, db.chart, db.postTrace, db.mailAt = nil, nil, nil, nil, nil
	local todo = {}
	for _, group in ipairs({db.history or {}, db.scans or {}}) do
		for _, data in pairs(group) do
			if not data.items.pages then todo[#todo + 1] = data end
		end
	end
	local data, source, ids, write, at
	local function advance()
		local stop = debugprofilestop() + BUDGET
		while debugprofilestop() < stop do
			if not data then
				data = table.remove(todo)
				if not data then return true end
				source, ids, write, at = data.items, itemIDs(data.items), writer(), 1
			end
			local id = ids[at]
			if id then
				write(id, source[id])
				at = at + 1
			else
				if data.items == source then data.items = write() views = {} end
				data = nil
			end
		end
	end
	local function step()
		local ok, finished = pcall(advance)
		if not ok then WC.Say("Market conversion failed. Original records retained.")
		elseif not finished then C_Timer.After(0, step) end
	end
	step()
end

function session.Event(event)
	if event == "PLAYER_LOGIN" then compact()
	elseif event == "AUCTION_HOUSE_SHOW" then
		if session.work then endScan("interrupted", "House changed") end
		session.house = WC.House.Here()
		local map = C_Map.GetBestMapForUnit("player")
		local pos = map and C_Map.GetPlayerMapPosition(map, "player")
		if pos then
			WowCompanionMarketDB.where = WowCompanionMarketDB.where or {}
			WowCompanionMarketDB.where[session.house] = { map = map, x = pos.x * 100, y = pos.y * 100 }
		end
		WC.Style.RedrawHeadIndicators()
	elseif event == "AUCTION_HOUSE_CLOSED" then
		if session.work then endScan("interrupted", "House closed during scan") end
		session.house = nil
		WC.Style.RedrawHeadIndicators()
	end
end
session.Receive = receive

local function scanWait()
	local last = WowCompanionMarketDB.scanAsked
	return last and math.max(0, last + COOLDOWN - time()) or 0
end
local function canScan()
	if not session.house then return false, "Not here" end
	if InCombatLockdown() then return false, "Combat" end
	if session.work then return false, "Reading" end
	local wait = math.ceil(scanWait())
	if wait > 0 then return false, ("Wait %d:%02d"):format(math.floor(wait / 60), wait % 60) end
	return true
end

-- The addon supplies a private queue at login. The catalogue reader
-- loads this file without an addon namespace or a house visit.
local _, market = ...
if market and not session.Scan then
	function market.OnOwnTrades(fn) session.ownTrades = fn end
	function session.Scan()
		if not pressing() then return nil, "Press" end
		local ok, why = canScan()
		if not ok then return nil, why end
		session.work = {}
		market.queue.Add("scan", session.work, function(ah)
			WowCompanionMarketDB.scanAsked = time()
			ah.ReplicateItems()
		end, function(err) endScan("failed", err) end)
		if not session.work and session.outcome.state == "failed" then return nil, session.outcome.reason end
		return true
	end
	function session.Requested()
		return market.queue.Out("scan") ~= nil
	end
	WC.KeptEvents("Market/Market", { "PLAYER_LOGIN", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "REPLICATE_ITEM_LIST_UPDATE" }, function(_, event)
		if event ~= "REPLICATE_ITEM_LIST_UPDATE" then return session.Event(event) end
		local work = session.work
		if work and market.queue.Done(work, event) then
			decode(work, session.Receive)
			market.queue.Pump()
		end
	end)
end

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
	if seconds > 0 then return units / seconds end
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
	local normal = days > 0 and WC.Stats.Middle(heldAt, days) or nil
	local sold, observed = WC.Stats.Middle(at, gone), rate(list, from)
	return { days = days / 86400, normal = normal, sold = sold, gone = gone,
		perDay = observed and observed * 86400 }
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
-- the newest record that listed the item: its lowest price each and when; read off the text, as lows
local function lastLow(hist, id)
	local each, at
	for taken, low in (rawOf(hist, id) or ""):gmatch("(%d+),([^,;]*)[^;]*") do
		low = tonumber(low)
		if low and low > 0 then each, at = low, tonumber(taken) end
	end
	return each, at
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
-- LastLow(house, id): the lowest price each (of any version) in the newest record that listed the
--   item, and when that was; nil with none.
-- Times(house): when that house was scanned, oldest first.
-- Archived(house): the last positive listing times, independent of price history.
-- Items(house, pace): every item in either history directory, without decoding price pages.
-- Scans(house): the scans of it still kept (KEEP), oldest first.
-- Each reads Blizzard's snapshots with the game's scans (historyOf): Latest(house, own)
-- the game's alone with own.
-- The one auction rule (AuctionPost posts by it, the Auction bag section and Counter Sell show it):
-- per unit, auction price p, vendor pay v; a sale nets p * (1 - cut) >= margin * v and gains at
-- least `gain` copper over vendoring all q. The deposit comes back on a sale, so it is no part of
-- this. The cut is the open house's, away from one the player's faction's. The player's terms
-- (WC.Market.Rule(), the settings page's Auction rows), kept in WowCompanionMarketDB.auction;
-- length: the game's auction length, 1 to 3.
local RULE = { margin = 1.25, gain = 200, length = 1 }
local function auctionRule()
	local db = WowCompanionMarketDB
	if not db then return RULE end
	db.auction = db.auction or {}
	for k, v in pairs(RULE) do if db.auction[k] == nil then db.auction[k] = v end end
	return db.auction
end

-- Trade adds the live search methods once at login, so the namespace stays put across file reloads.
WC.Market = WC.Market or {}
local M = WC.Market
M.MIN_DAYS = 1
M.ItemIDs = itemIDs
M.LISTING = LISTING
M.Bonuses = bonusesOf
-- an item's version, the one definition: its link's bonus IDs ("" with none), as the reads key their
-- listings; exact and local, nothing asked of the game (an item key's isEquipment was nil for an item
-- not yet cached, which left it unpriced, 2026-12-06)
function M.Version(link) return bonusesOf(link) or "" end
M.CanScan = canScan
M.ScanWait = scanWait
M.Scan = session.Scan
-- A queued scan has not yet used the account cooldown.
function M.ScanState()
	local work = session.work
	if not work then return session.outcome end
	local state = ({ "receiving", "resolving", "validating" })[work.stage]
	return { state = state or (session.Requested() and "requested" or "queued"), house = session.house }
end
function M.Reading()
	local work = session.work
	if not work then return end
	if not work.stage then return 0, nil end
	return work.done, work.of, work.stage, 3
end
function M.Home() return UnitFactionGroup("player") end
function M.Neutral() return "Neutral" end
function M.Open() return session.house end
function M.Where(h) return WowCompanionMarketDB.where and WowCompanionMarketDB.where[h] end
function M.Cut(h) return WC.House.Cut(h or session.house) end
M.Rule = auctionRule
function M.Worth(p, v, q)
	local r = auctionRule()
	local net = WC.House.Pays(p, session.house)
	return net >= r.margin * v and q * (net - v) >= r.gain
end
-- own: the game's scans only (a scan errand asks for one taken in the game)
function M.Latest(h, own)
	local best = not own and api(h) and api(h).scan or nil
	for _, s in ipairs(WowCompanionMarketDB.scans or {}) do
		if s.house == h and (not best or s.taken > best.taken) then best = s end
	end
	if best then open(best.items) end
	return best
end
M.CatalogueView = historyOf
-- A scan's prepared catalogue, one a house and gone with the house's next scan:
-- { scan (the ID of the scan it was made from), format, own, blocks, orders }.
-- blocks: the encoded rows of what it has up, by ID: id, up, low, normal, perDay, and the level and name
-- the orders were made by (empty: none).
-- orders: the IDs of each of the Counter's sorted orders.
-- own: the game's own newest read when the measures were worked out (0: none): they hold for that
-- history alone. Sales.lua brings a snapshot's beside it (src/auctions.rs); KeepCatalogue saves an own
-- scan's, apart from the scan (the PC archives scans whole).
local CATALOGUE_ROW = "(%d+)\t(%d+)\t(%d*)\t(%d*)\t([^\t]*)\t(%d*)\t([^\n]*)"
local function ownNewest(h)
	local view = historyOf(h)
	return view and view.last or 0
end
function M.Catalogue(h, scan)
	local c = scan.api and api(h).catalogue or (WowCompanionMarketDB.catalogues or {})[h]
	if c and c.scan == scan.id and c.format == CATALOGUE_ROW and c.own == ownNewest(h) then return c end
end
-- a block's rows: an iterator of their fields, each as text
function M.CatalogueRows(block) return inflate(block):gmatch(CATALOGUE_ROW) end
-- row(id) -> up, low, normal, perDay, level, name. pace() is asked at each row (it may yield).
-- Blizzard's snapshots are never saved here, so theirs is Sales.lua's alone to bring.
function M.KeepCatalogue(h, scan, ids, row, orders, pace)
	if scan.api then return end
	local blocks, lines, size = {}, {}, 0
	local function flush()
		blocks[#blocks + 1] = encode(table.concat(lines, "\n"))
		lines, size = {}, 0
	end
	for _, id in ipairs(ids) do
		local up, low, normal, perDay, level, name = row(id)
		local line = ("%d\t%.0f\t%s\t%s\t%s\t%s\t%s"):format(id, up, low and ("%.0f"):format(low) or "",
			normal and ("%.0f"):format(normal) or "", perDay and ("%.17g"):format(perDay) or "", level or "", name or "")
		if size + #line > 48000 then flush() end
		lines[#lines + 1], size = line, size + #line + 1
		pace()
	end
	if size > 0 then flush() end
	local db = WowCompanionMarketDB
	db.catalogues = db.catalogues or {}
	db.catalogues[h] = { scan = scan.id, format = CATALOGUE_ROW, own = ownNewest(h), blocks = blocks, orders = orders }
end
function M.Evidence(h, id)
	local hist = historyOf(h)
	if not hist then return nil end
	return evidence(hist, id)
end
function M.Demand(h, id, price)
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
	local observed = rate(list, from, price)
	if units == 0 or not observed or observed <= 0 then return nil end
	local perHour = observed * 3600
	local ahead = 0
	for count, buyout in (latest.items[id] or ""):gmatch(LISTING) do
		count, buyout = tonumber(count), tonumber(buyout)
		if count > 0 and buyout > 0 and math.floor(buyout / count) <= price then
			ahead = ahead + count
		end
	end
	return { days = days / 86400, sales = sales, perHour = perHour, ahead = ahead,
		age = (time() - latest.taken) / 3600 }
end
function M.Scans(h)
	local out = {}
	for _, s in ipairs(WowCompanionMarketDB.scans or {}) do
		if s.house == h then out[#out + 1] = s end
	end
	if api(h) and api(h).scan then out[#out + 1] = api(h).scan end
	for _, scan in ipairs(out) do open(scan.items) end
	table.sort(out, function(a, b) return a.taken < b.taken end)
	return out
end
-- every read of a house there is a record of, newest first: { taken, hourly (Blizzard's
-- snapshot, else a scan made in the game), items (how many items it listed; nil for a scan
-- recorded before the history kept counts) }: every scan the game's history holds, and every
-- hourly read the PC still keeps (its `reads`: times and sizes of the kept month, though their
-- prices reach the game only for the newest two days, src/auctions.rs)
function M.Reads(h)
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
		if not listed[s] then listed[s] = #itemIDs(s.items) end
		r.items = r.items or listed[s]
	end
	table.sort(out, function(a, b) return a.taken > b.taken end)
	return out
end
function M.Times(h)
	local hist = historyOf(h)
	return hist and hist.times or {}
end
function M.Archived(h)
	local seen = WowCompanionMarketAPI and WowCompanionMarketAPI.seen
	return seen and seen[h] or {}
end
function M.HasItem(h, id)
	local hist = historyOf(h)
	return hist and (hist.mine[id] or hist.extra and hist.extra[id]) ~= nil
end
function M.Items(h, pace)
	local hist, out = historyOf(h), {}
	if not hist then return out end
	local mine, extra = hist.mine, hist.extra
	for _, id in ipairs(itemIDs(mine)) do
		out[#out + 1] = id
		if pace then pace() end
	end
	if extra then
		for _, id in ipairs(itemIDs(extra)) do
			if not mine[id] then out[#out + 1] = id end
			if pace then pace() end
		end
	end
	return out
end
function M.Series(h, id)
	local hist = historyOf(h)
	return hist and series(hist, id) or {}
end
function M.Lows(h, id, from)
	local hist = historyOf(h)
	return hist and lows(hist, id, from) or {}
end
function M.LastLow(h, id)
	local hist = historyOf(h)
	if hist then return lastLow(hist, id) end
end

local scan = session.Scan
function WCMarketScan()
	press("WCMarketScan", function()
		local ok, why = scan()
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
