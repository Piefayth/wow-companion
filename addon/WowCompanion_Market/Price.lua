-- The price capability (Core's Engine.lua, Capabilities) from the house's own reads (Market.lua):
-- the game's scans and Blizzard's hourly snapshots of every house, so prices exist without a scan
-- in the game. One source for every price of ours: the bags' verdict, the auction plan, Make Room,
-- the Haul, errands, the Counter tab and the Compendium read the same listings.
--
-- valuation(id, house): gross copper each, house (default home), observation time and basis.
-- Only partial fills prove purchases. Without them, price the last unit of one stack.
-- auction uses the open house, else home.
-- auction(link): the cheapest listing each of that exact version in the house's newest read;
-- auction(itemID): the cheapest of any version. When the newest read lists none, the item's usual
-- price there (WC.Market.Evidence's normal, which every version shares: so only for an item ID or
-- an item with one version; a gear version unlisted has no price).
-- lowest(look, link): the cheapest of that exact version in a look (ReadModel.lua), nil with none.
-- last(link, as, commodity): the last price known of that exact version at the open house (else
-- home) and when it was read: the newest of its kept look (as: Trade's LookKey) and the kept scans;
-- for a commodity, which has one version, the history's records after those. nil with none.
-- kind(link): the version, as the reads key it: "<id>" or, for an item with bonus IDs (on Forever a
-- random suffix), "<id>:<bonus>:<bonus>".
-- The market capability: item(item, house) -> { house, taken (its newest read), floor, ladder,
-- listed (units) and auctions in that read; normal, sold (the median price of what left), gone (units
-- that left: sold, expired or cancelled, never told apart here), perDay, days (WC.Market.Evidence);
-- seen (the reads that saw it) and weekdays (those reads by weekday, 1 Sunday: { reads, floor, the
-- median of their cheapest listings, nil when none listed one }) }, nil with no house;
-- lines(item, house) -> those facts as WC.Lines rows, the one block every page shows them by.
local Mk, T = WC.Market, WC.Trade
local search, searching = Mk.Search, Mk.Searching
-- one listing with its bonuses: count, buyout, band, bonuses ("" when none)
local ROW = "([^,;]+),([^,;]+),[^,;]+,?([^;]*)"

local function idOf(item)
	if type(item) == "number" then return item end
	return tonumber(type(item) == "string" and item:match("item:(%d+)") or nil)
end

-- each read's cheapest per item and version, worked out once per read (the auction plan asks every
-- bag item at every draw: 0.3 ms each, parsing the item's listings, 2026-12-04)
local lows = setmetatable({}, { __mode = "k" })
local function cheapest(scan, id, want)
	local known = lows[scan]
	if not known then
		known = {}
		lows[scan] = known
	end
	local key = want and (id .. ":" .. want) or id
	local low = known[key]
	if low == nil then
		low = false
		for count, buyout, bonuses in (scan.items[id] or ""):gmatch(ROW) do
			count, buyout = tonumber(count), tonumber(buyout)
			if count and buyout and count > 0 and buyout > 0 and (want == nil or bonuses == want) then
				local each = math.floor(buyout / count)
				if not low or each < low then low = each end
			end
		end
		known[key] = low
	end
	return low or nil
end

local function lowest(look, link)
	local want, low = Mk.Version(link), nil
	for _, r in ipairs(look.rows) do
		if r.each and r.each > 0 and (r.link and Mk.Version(r.link) or "") == want and (not low or r.each < low) then low = r.each end
	end
	return low
end

-- The last price the scans and the history hold of a version, { each, at }, false for none: worked
-- out once until the house's newest read changes.
local lastRead = {}
local function readLast(h, id, want, commodity)
	local newest = Mk.Latest(h)
	if lastRead.scan ~= newest then lastRead = { scan = newest } end
	local key = id .. ":" .. want .. (commodity and ":commodity" or "")
	local got = lastRead[key]
	if got == nil then
		got = false
		local scans = Mk.Scans(h)
		for i = #scans, 1, -1 do
			local each = cheapest(scans[i], id, want)
			if each then got = { each = each, at = scans[i].taken } break end
		end
		if not got and commodity then
			local each, at = Mk.LastLow(h, id)
			got = each and { each = each, at = at } or false
		end
		lastRead[key] = got
	end
	return got
end

local function resolveHouse(name)
	if type(name) == "string" and name ~= "" then
		local low = name:lower()
		if low == "horde" then return "Horde" end
		if low == "alliance" then return "Alliance" end
		if low == "neutral" or low == "booty bay" then return "Neutral" end
		return name
	end
	return Mk.Open() or Mk.Home()
end

local function ladderOf(latest, id, limit, version)
	local raw = latest and latest.items and latest.items[id]
	if not raw then return {}, 0, 0, 0 end
	local byPrice, totalUnits, totalAuctions, bidOnly = {}, 0, 0, 0
	for count, buyout, bonuses in raw:gmatch(ROW) do
		count, buyout = tonumber(count), tonumber(buyout)
		local matches = version == nil or version == bonuses
		if matches and count and count > 0 and buyout == 0 then
			bidOnly, totalAuctions = bidOnly + count, totalAuctions + 1
		end
		if matches and count and buyout and count > 0 and buyout > 0 then
			local each = buyout / count
			local r = byPrice[each]
			if not r then
				r = { each = each, count = 0, listings = 0 }
				byPrice[each] = r
			end
			r.count = r.count + count
			r.listings = r.listings + 1
			totalUnits = totalUnits + count
			totalAuctions = totalAuctions + 1
		end
	end
	local out = {}
	for _, r in pairs(byPrice) do out[#out + 1] = r end
	table.sort(out, function(a, b) return a.each < b.each end)
	if limit and #out > limit then
		for i = #out, limit + 1, -1 do out[i] = nil end
	end
	return out, totalUnits + bidOnly, totalAuctions, bidOnly
end

local marginal = {}
local function valuation(id, house)
	local h = house or Mk.Home()
	if not h then return end
	local demand = WowCompanionMarketDemand
	local cell = demand and demand[h] and demand[h][id]
	if cell and cell.clearing then return cell.clearing, h, demand.at, "Filled (24h)" end
	local scan = Mk.Latest(h)
	if not (scan and scan.items[id]) then return end
	if marginal.scan ~= scan then marginal = { scan = scan } end
	if not marginal[id] then
		local needed = C_Item.GetItemMaxStackSizeByID(id)
		if not needed or needed < 1 then return end
		local units = 0
		for _, rung in ipairs(ladderOf(scan, id)) do
			units = units + rung.count
			if units >= needed then
				marginal[id] = rung.each
				break
			end
			if units > 0 then marginal[id] = {rung.each, units, needed} end
		end
	end
	local value = marginal[id]
	if type(value) == "table" then return value[1], h, scan.taken, "Thin", value[2], value[3] end
	if value then return value, h, scan.taken, "Stack depth" end
end

local provided
provided = {
	letters = function() return WC.Mail.Letters() end,
	house = resolveHouse,
	search = search,
	livePrice = function(item, houseName)
		local id = idOf(item)
		local open = id and Mk.Open()
		if not open or resolveHouse(houseName) ~= open then return nil, nil end
		local l = T.FreshItem(id)
		if l then
			local first = l.rows and l.rows[1]
			local bidUnits = 0
			for _, b in ipairs(l.bids or {}) do bidUnits = bidUnits + (b.units or 0) end
			return {
				id = id, house = l.house or open,
				floor = first and first.each or nil,
				listed = l.total or 0,
				bidOnly = bidUnits,
				at = l.at, full = l.full == true,
			}, "fresh"
		end
		if searching(id) then return nil, "searching" end
		if T.FailedItem(id) then return nil, "failed" end
		if WC.Held() or T.Pending() or searching() or not T.Ready() then return nil, "held" end
		return nil, "needed"
	end,
	scanAge = function(houseName)
		local h = resolveHouse(houseName)
		local latest = h and Mk.Latest(h)
		return latest and latest.taken or nil
	end,
	item = function(item, houseName)
		local id = idOf(item)
		if not id then return nil end
		local h = resolveHouse(houseName)
		if not h then return nil end
		local latest = Mk.Latest(h)
		local ev = Mk.Evidence(h, id)
		local version = type(item) == "string" and Mk.Version(item) or nil
		local rungs, listed, auctions, bidOnly = ladderOf(latest, id, 8, version)
		local floor = rungs[1] and math.floor(rungs[1].each) or nil
		local value, _, at, basis = valuation(id, h)
		-- the reads that saw it by weekday (date's wday: 1 is Sunday), each day's read count beside its
		-- median floor, so a weekday pattern is read from prices and never from a day seen once
		local lows, weekdays, seen, priced = { {}, {}, {}, {}, {}, {}, {} }, {}, 0, 0
		for _, r in ipairs(Mk.Series(h, id) or {}) do
			local d = date("*t", r.taken).wday
			if r.low and r.low > 0 then
				lows[d][#lows[d] + 1] = r.low
				priced = priced + 1
			end
			weekdays[d] = { reads = (weekdays[d] and weekdays[d].reads or 0) + 1 }
			seen = seen + 1
		end
		for d, day in pairs(weekdays) do
			local l = lows[d]
			table.sort(l)
			if #l > 0 then day.floor = (l[math.floor((#l + 1) / 2)] + l[math.floor(#l / 2) + 1]) / 2 end
		end
		return {
			id = id, house = h,
			floor = floor, valuation = value, basis = basis, valuedAt = at,
			normal = ev and ev.normal or nil,
			sold = ev and ev.sold or nil,
			gone = ev and ev.gone or nil,
			perDay = ev and ev.perDay or nil,
			days = ev and ev.days or nil,
			listed = listed, bidOnly = bidOnly,
			auctions = auctions,
			taken = latest and latest.taken or nil,
			ladder = rungs,
			seen = seen, priced = priced, weekdays = weekdays,
		}
	end,
	-- what the house says of an item, as WC.Lines rows: one block for every page that shows it (the
	-- panel's chart and the Compendium's said "Sold / day" and "Left the house" of the same reads, round 22)
	lines = function(item, houseName)
		local S = WC.Style
		local m = provided.item(item, houseName)
		local out = { { kind = "head", text = (m and (m.house .. " MARKET") or "MARKET"):upper(), value = m and m.taken and S.Ago(m.taken) or nil } }
		if not (m and m.taken) then
			out[#out + 1] = { text = "No read of this house yet", kind = "dim" }
			return out
		end
		out[#out + 1] = { text = "Floor", value = m.floor and S.Money(m.floor) or m.bidOnly > 0 and "Bid only" or "None listed" }
		if m.valuation then out[#out + 1] = { text = m.basis, value = S.Money(m.valuation) } end
		if m.normal then out[#out + 1] = { text = m.priced > 1 and "Usual" or "Last observed", value = S.Money(m.normal) } end
		if m.listed > 0 then out[#out + 1] = { text = "Listed", value = ("%s (%d)"):format(S.Count(m.listed), m.auctions) } end
		-- what left the house was sold, expired or cancelled: the reads never tell which
		if m.gone and m.gone > 0 then
			out[#out + 1] = { text = "Left the house", value = ("%s in %d d"):format(S.Count(m.gone), math.floor(m.days + 0.5)) }
			if m.sold then out[#out + 1] = { text = "Left at (median)", value = S.Money(m.sold) } end
			out[#out + 1] = { text = "Sold, expired or cancelled", kind = "dim" }
		end
		if m.seen > 0 then
			-- a row a weekday: its reads and the median of their floors (never one string of days, R8 runecloth)
			out[#out + 1] = { kind = "head", text = "FLOOR BY WEEKDAY" }
			for d = 1, 7 do
				local day = m.weekdays[d]
				-- a day of a week that began on a Sunday (2026-11-01), named by the game's own date
				if day then
					out[#out + 1] = { text = date("%A", time({ year = 2026, month = 11, day = d, hour = 12 })),
						count = ("%d %s"):format(day.reads, day.reads == 1 and "read" or "reads"),
						value = day.floor and S.Money(math.floor(day.floor + 0.5)) or "No buyout observed" }
				end
			end
		end
		if #m.ladder > 0 then
			out[#out + 1] = { kind = "head", text = "LADDER" }
			local most = 1
			for _, r in ipairs(m.ladder) do most = math.max(most, r.count) end
			for i = 1, math.min(5, #m.ladder) do
				local r = m.ladder[i]
				out[#out + 1] = { text = S.Money(r.each), count = S.Count(r.count), bar = r.count / most }
			end
		end
		return out
	end,
	history = function(item, houseName)
		local id = idOf(item)
		local h = resolveHouse(houseName)
		if not (id and h) then return {} end
		local out = {}
		for _, r in ipairs(Mk.Series(h, id) or {}) do
			out[#out + 1] = { t = r.taken, low = (r.low and r.low > 0) and r.low or nil, gone = r.gone or 0 }
		end
		return out
	end,
	ladder = function(item, houseName, limit)
		local id = idOf(item)
		local h = resolveHouse(houseName)
		local latest = h and Mk.Latest(h)
		if not (id and latest) then return {} end
		return (ladderOf(latest, id, limit or 8, type(item) == "string" and Mk.Version(item) or nil))
	end,
}
WC.Provide("market", "Market", provided, { rank = 10 })

WC.Provide("price", "Market", {
	valuation = valuation,
	auction = function(item)
		local id = idOf(item)
		if not id then return nil end
		local want = type(item) == "string" and Mk.Version(item) or nil
		local h = Mk.Open() or Mk.Home()
		local latest = h and Mk.Latest(h)
		local low = latest and cheapest(latest, id, want)
		if low then return low end
		if want and want ~= "" then return nil end
		local ev = h and Mk.Evidence(h, id)
		return ev and ev.normal or nil
	end,
	lowest = lowest,
	last = function(link, as, commodity)
		local id = idOf(link)
		if not id then return nil end
		local look = T.Kept(as)
		local each = look and lowest(look, link)
		local read = readLast(Mk.Open() or Mk.Home(), id, Mk.Version(link), commodity)
		if read and not (each and look.at >= read.at) then return read.each, read.at end
		if each then return each, look.at end
	end,
	kind = function(link)
		local id = idOf(link)
		if not id then return nil end
		local v = Mk.Version(link)
		return v ~= "" and (id .. ":" .. v) or tostring(id)
	end,
}, { rank = 10 })
