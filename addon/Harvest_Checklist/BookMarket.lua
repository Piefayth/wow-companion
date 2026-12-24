-- Auction reads, listings and dated quotes.
local C = HarvestChecklist
local Src, R, S = C.Sources, C.Game, WC.Style
local Fmt, Store = C.BookFormat, C.BookStore
local me, money = Fmt.me, Fmt.money
local spent = Store.spent
local MK = C.BookMarket or { summary = {}, made = {} }
C.BookMarket = MK

-- The market (the window design, 2.1 to 2.3): what Market's reads say of an item at a house
-- (WowCompanion_Market, when loaded). An item's facts: the cheapest each and how many are up in the
-- newest read, its usual band (the middle half of its cheapest prices read over the last MK.USUAL_DAYS:
-- the reads' 25th to 75th, a fact with a definition, never a verdict), how many leave a day
-- (Market's estimate), the reads for the chart. The Market list: Yours (what the bags hold, the
-- player's auctions up), then the house's every item ordered by a stated
-- measure; every item's facts made a few milliseconds a frame (MK.work) once asked.
MK.USUAL_DAYS = 14
MK.CHIPS = { { key = "all", name = "Yours" }, { key = "gone", name = "Most left" }, { key = "under", name = "Under usual" },
	{ key = "over", name = "Over usual" }, { key = "every", name = "All" } }
function MK.house() local Mk = Src.Market() return Mk and Mk.Home() end
function MK.chartHouse()
	local Mk = Src.Market()
	return Mk and (Mk.Open and Mk.Open() or Mk.Home())
end
function MK.invalidate() MK.home = nil end
-- who the purchases made from a recipe's page are (WC.Trade's `by`)
MK.BUYER = "recipe"
-- a quote held for a recipe's page and not yet bought at, let go
local function letGo()
	local T = Src.Trade()
	local b = T.Pending()
	if b and b.by == MK.BUYER then T.CancelPurchase("left") end
end
local function setVisit(q)
	local old = MK.visit
	MK.visit = q
	if old and old.amounts then letGo() end
end
function MK.clearVisit(keepPlace)
	if not keepPlace or (MK.visit and MK.visit.place ~= keepPlace) then setVisit(nil) end
end
function MK.currentVisit() return MK.visit end
function MK.isVisit(q) return q ~= nil and q == MK.visit end
function MK.visitStatus()
	local q = MK.visit
	return q ~= nil, q and q.wait == true or false
end
function MK.visitFor(place, item)
	local q = MK.visit
	if q and q.id and q.place == place and (not item or q.id == item) then
		return q, q.house, q.look
	end
end
-- A recipe's page at the house: the listings of each material missing, asked for once (`asked`) and
-- again only when a press changed them or the player asks. What came is Trade's to say. `amounts`:
-- the units the player set to buy of a material, in place of what is missing.
local function readMaterials(p, house, missing, refresh)
	local T, q = Src.Trade(), MK.visit
	if not (q and q.place == p and q.house == house) then
		q = { place = p, house = house, asked = {}, amounts = {} }
		setVisit(q)
	elseif refresh then q.asked = {} end
	for _, id in ipairs(missing) do
		if not q.asked[id] then
			q.asked[id] = true
			local function again() if MK.visit == q then Store.dirty("list") end end
			-- drawn again as the listings grow too old to buy from
			local function expire()
				local l = T.FreshItem(id)
				if l then C_Timer.After(l.at + WC.ReadModel.FRESH + 1 - time(), again) end
			end
			if T.FreshItem(id) then expire() else T.LookItem(id, function() again() expire() end) end
		end
	end
end
function MK.readAgain()
	local q = MK.visit
	if q and q.asked then
		q.asked = {}
		Store.dirty("list")
	end
end
-- the units of material id the next press buys (nil: what is missing); a quote for the units before is let go
function MK.setAmount(id, units)
	MK.visit.amounts[id] = units
	letGo()
	Store.dirty("list")
end
-- Only the current visit can publish its dated observation. missing: the items a recipe's page has
-- to buy (nil for any other place).
function MK.priceVisit(p, refresh, missing)
	local t, Mk = Src.Trade(), Src.Market()
	local id = p.kind == "thing" and tonumber(p.key:match("^item:(%d+)$")) or p.kind == "chart" and p.item
	local house = (id or missing) and t and t.LookItem and Mk and Mk.Open and Mk.Open()
	local q = MK.visit
	if not house or (p.house and p.house ~= house) then return setVisit(nil) end
	if missing then return readMaterials(p, house, missing, refresh) end
	if q and q.place == p and q.house == house and q.id == id and (not refresh or q.wait) then return end
	q = { place = p, house = house, id = id, wait = true }
	setVisit(q)
	Store.dirty("list")
	t.LookItem(id, function(l, why)
		local M = Src.Market()
		if MK.visit ~= q or not M or M.Open() ~= house then return end
		local look
		if not why and l and l.at and l.id == id and l.house == house and l.full and not l.partial then look = l end
		MK.visit = { place = p, house = house, id = id, wait = false, look = look }
		Store.dirty("list")
	end)
end
function MK.quoteLabel(q)
	return q.look and date("Checked %b %d, %H:%M:%S", q.look.at) or "Listings"
end
function MK.quoteWords(q)
	if q.wait then return "Reading listings" end
	local l = q.look
	if not l then return "No current quote" end
	local r = l.rows[1]
	if r then return money(r.each) .. " each" end
	if l.full and l.total ~= nil then return l.total == 0 and "None listed" or "No buyout" end
	return "No buyout seen"
end
function MK.houses()
	local Mk = Src.Market()
	if not Mk then return {} end
	return { Mk.Home(), Mk.Neutral() }
end
-- A complete fresh look supersedes the snapshot, even when it contains no buyouts.
function MK.depth(house, id, version)
	local Mk, trade = Src.Market(), Src.Trade()
	local open = Mk and Mk.Open and Mk.Open()
	local look = open == house and trade and trade.FreshItem and trade.FreshItem(id)
	local rows, units = {}, 0
	local function add(each, n, variant, auction)
		if each > 0 and n > 0 and (not version or version == variant) then
			rows[#rows+1] = { each = each, units = n, variant = variant, auction = auction }
			units = units + n
		end
	end
	local current = look and look.full and not look.partial and look.house == house and look.id == id and look.at
	local scan = not current and Mk and Mk.Latest(house)
	if current then
		for _, r in ipairs(look.rows) do
			if not r.mine and (look.commodity or r.auctionID) then
				add(r.each, r.units, r.link and Mk.Version(r.link) or "", r.auctionID)
			end
		end
	elseif scan then
		for n, amount, bonuses in (scan.items[id] or ""):gmatch("([^,;]+),([^,;]+),[^,;]+,?([^;]*)") do
			if tonumber(n) > 0 then add(tonumber(amount) / tonumber(n), tonumber(n), bonuses) end
		end
	end
	table.sort(rows, function(a,b) return a.each < b.each end)
	return { rows = rows, units = units, house = house, current = current ~= nil and current ~= false,
		commodity = current and look.commodity,
		at = current or scan and scan.taken }
end

function MK.latest(house, id)
	local Mk = Src.Market()
	local f = { id = id, up = 0, house = house }
	local latest = Mk.Latest(house)
	if latest then
		f.read = latest.taken
		for count, buyout in (latest.items[id] or ""):gmatch(Mk.LISTING) do
			count, buyout = tonumber(count), tonumber(buyout)
			if count and buyout and count > 0 and buyout > 0 then
				local each = math.floor(buyout / count)
				f.up = f.up + count
				if not f.cheapest or each < f.cheapest then f.cheapest = each end
			end
		end
	end
	return f
end
-- (withReads: its reads for the chart and their count too, from its records; without, the lows of
-- the usual's days read off the records' text)
local function usualFrom(f) return (f.read or time()) - MK.USUAL_DAYS * 86400 end
function MK.facts(house, id, withReads)
	local Mk, f = Src.Market(), MK.latest(house, id)
	local from = usualFrom(f)
	local lows
	if withReads then
		local reads, series = {}, Mk.Series(house, id)
		lows = {}
		for _, r in ipairs(series) do
			reads[#reads + 1] = { t = r.taken, low = r.low > 0 and r.low or nil, gone = r.gone }
			if r.taken >= from and r.low > 0 then lows[#lows + 1] = r.low end
		end
		f.reads, f.count = reads, #series
	else
		lows = Mk.Lows(house, id, from)
	end
	MK.usual(f, lows)
	local ev = Mk.Evidence(house, id)
	f.perDay = ev and ev.perDay
	return f
end
-- the usual band of facts f from its lows of the usual's days (sorted here)
function MK.usual(f, lows)
	table.sort(lows)
	if #lows > 0 then
		f.usualLo = lows[math.floor((#lows - 1) * 0.25) + 1]
		f.usualHi = lows[math.floor((#lows - 1) * 0.75) + 1]
	end
end
-- a read's age, as every page says one
MK.ago = S.Ago
-- Keep the buy floor visible beside the gross per-unit estimate used to value loot.
function MK.priceRows(f)
	local out = {}
	if f.cheapest then out[#out + 1] = { "Last scan", money(f.cheapest, true), role = "lead", sub = ("%d up"):format(f.up) }
	elseif f.read then out[#out + 1] = { "Last scan", "No buyout seen", role = "lead" } end
	local price = WC.Use("price")
	if price and price.valuation then
		local value, _, _, basis = price.valuation(f.id, f.house)
		if value then out[#out + 1] = { basis, money(value, true), role = "secondary" } end
	end
	if f.usualLo then out[#out + 1] = { "Usual", ("%s to %s"):format(money(f.usualLo, true), money(f.usualHi, true)), role = "secondary" } end
	if f.perDay then out[#out + 1] = { "Leaves", f.perDay >= 1 and ("%d a day"):format(math.floor(f.perDay + 0.5)) or "under 1 a day", role = "secondary" } end
	if f.read then
		local prefix = f.house .. "   "
		out[#out + 1] = { "Read", prefix .. MK.ago(f.read), role = "detail", sample = prefix .. S.AGE_SAMPLE }
	end
	if #out > 0 then out.heading = "Appraisal" end
	return out
end
-- What each Market list but Yours reads of every item the house has history of, beyond the newest
-- read's cheapest (MK.latest): Most left how many leave a day (Market's Evidence), Under and Over
-- usual the usual band, All its name to sort by. A list reads only its own (each read every item's
-- facts whole, a month of reads made into records an item: 28 s of slices before any list showed,
-- 2026-12-09), a few milliseconds a frame, then gathers and sorts its items and makes their rows a
-- slice at a time (WC.Sorting: sorted in the frame the read ended, 135 ms), and keeps them until
-- the house is read anew (MK.fresh).
local LISTS = {
	gone = { need = "gone", keep = function(f) return f.perDay and f.perDay > 0 end,
		before = function(a, b) if a.perDay ~= b.perDay then return a.perDay > b.perDay end return a.id < b.id end },
	under = { need = "usual", keep = function(f) return f.cheapest and f.usualLo and f.cheapest < f.usualLo end,
		before = function(a, b)
			local ka, kb = 1 - a.cheapest / a.usualLo, 1 - b.cheapest / b.usualLo
			if ka ~= kb then return ka > kb end
			return a.id < b.id
		end },
	over = { need = "usual", keep = function(f) return f.cheapest and f.usualHi and f.cheapest > f.usualHi end,
		before = function(a, b)
			local ka, kb = a.cheapest / a.usualHi, b.cheapest / b.usualHi
			if ka ~= kb then return ka > kb end
			return a.id < b.id
		end },
	-- by name: the names the game has, each asked once (a row asks for its own as it is painted), those
	-- it has not sent after, by ID
	every = { need = "name", keep = function() return true end,
		before = function(a, b) if a.name ~= b.name then return a.name < b.name end return a.id < b.id end },
}
local STEP = 64 -- items between looks at the clock
-- what a list reads of item id into its facts f
local function read(need, house, id, f)
	if need == "gone" then
		local ev = Src.Market().Evidence(house, id)
		f.perDay = ev and ev.perDay
	elseif need == "usual" then
		MK.usual(f, Src.Market().Lows(house, id, usualFrom(f)))
	else
		f.name = R.ItemName(id) or "\255"
	end
end
-- the shown list's work: true as its rows are made
function MK.work(place, filter, row)
	local list = LISTS[filter]
	local q = MK.queue
	if place.set ~= "market" or not list or not q or MK.made[filter] then return false end
	local house = MK.house()
	local need = list.need
	local k = MK.reads[need] or 1
	while k <= #q do
		if k % STEP == 0 and spent() then
			MK.reads[need] = k
			return false
		end
		local id = q[k]
		local f = MK.summary[id]
		if not f then
			f = MK.latest(house, id)
			MK.summary[id] = f
		end
		read(need, house, id, f)
		k = k + 1
	end
	MK.reads[need] = k
	local o = MK.making[filter]
	if not o then
		o = { items = {}, k = 1 }
		MK.making[filter] = o
	end
	if not o.job then
		while o.k <= #q do
			if o.k % STEP == 0 and spent() then return false end
			local f = MK.summary[q[o.k]]
			if list.keep(f) then o.items[#o.items + 1] = f end
			o.k = o.k + 1
		end
		o.job, o.k, o.rows = WC.Sorting(o.items, list.before), 1, {}
	end
	if not o.job.out then
		repeat
			if spent() then return false end
		until WC.SortSome(o.job, 400)
	end
	local out = o.job.out
	while o.k <= #out do
		if o.k % STEP == 0 and spent() then return false end
		local f = out[o.k]
		o.rows[#o.rows + 1] = row(f.id, f)
		o.k = o.k + 1
	end
	if #o.rows == 0 then o.rows[1] = { note = "None", key = "note" } end
	MK.made[filter], MK.making[filter] = o.rows, nil
	if MK.staleMade then MK.staleMade[filter] = nil end
	return true
end
-- how far the shown list is, of twice its items: its items read, then gathered, sorted and made into rows
function MK.progress(_, ent)
	local filter = ent.filter
	local q, list = MK.queue, LISTS[filter]
	if not (q and list) then return 0, 0 end
	local n = #q
	local o = MK.making[filter]
	local made = 0
	if o and not o.job then made = (o.k - 1) / math.max(1, n) / 3
	elseif o and not o.job.out then made = (1 + o.job.share) / 3
	elseif o then made = (2 + (o.k - 1) / math.max(1, #o.job.out)) / 3 end
	return math.min(n, (MK.reads[list.need] or 1) - 1) + made * n, 2 * n
end
function MK.pending(ent)
	local filter = ent.filter
	return ent.place.set == "market" and LISTS[filter] ~= nil and Src.Market() ~= nil and MK.queue ~= nil and not MK.made[filter]
end
-- the reads changed (a new scan or snapshot): every list made again when next asked,
-- holding previous rows (MK.staleMade) for stale-while-revalidate until the rebuild finishes
function MK.fresh()
	local Mk = Src.Market()
	local house = MK.house()
	local latest = house and Mk.Latest(house)
	local at = latest and latest.taken
	if MK.at ~= at or MK.home ~= house then
		MK.at, MK.home = at, house
		MK.staleMade = MK.made or {}
		MK.summary, MK.queue, MK.reads, MK.making, MK.made = {}, nil, {}, {}, {}
	end
	return latest
end
function MK.onItemArrived(id)
	local f = MK.summary and MK.summary[id]
	if not (f and f.name == "\255") then return end
	local name = R.ItemName(id)
	if not name then return end
	f.name = name
	if MK.made and MK.made.every then
		MK.staleMade = MK.staleMade or {}
		MK.staleMade.every = MK.made.every
		MK.made.every = nil
	end
	if MK.making then MK.making.every = nil end
end
MK.bus = MK.bus or WC.Module("HarvestChecklist/BookMarket")
MK.bus:On("ITEM_ARRIVED", function(ids)
	for id, ok in pairs(ids or {}) do
		if ok then MK.onItemArrived(id) end
	end
end)
-- A press drops the listings it was made from. A material bought is asked for at what is missing now.
MK.bus:On("AH_BOUGHT", function(id)
	local q = MK.visit
	if q and q.amounts then q.amounts[id] = nil end
	MK.readAgain()
end)
MK.bus:On("AH_PRESS_FAILED", function(by) if by == MK.BUYER then MK.readAgain() end end)
function MK.bankState()
	if R.BankOpen() then return { open = true } end
	local at = Store.book.banked and C.Checkpoint.Fetch(Store.book.banked, me())
	if at then return { open = false, at = at, age = MK.ago(at) } end
end
-- Closed bank tabs cannot be enumerated. Keep their identities per character
-- and ask for current counts only for items found there or in the bags.
WC.KeptEvents("HarvestChecklist/BookMarket",
	{ "BAG_UPDATE_DELAYED", "PLAYERBANKSLOTS_CHANGED", "PLAYER_EQUIPMENT_CHANGED", "BANKFRAME_OPENED" },
	function()
		MK.heldNow = nil
		if R.BankOpen() then
			local ids = WC.LiveValue.BankItems()
			if ids then
				local db = HarvestChecklistDB
				db.bankItems = db.bankItems or {}
				db.bankItems[me()] = ids
			end
		end
	end)
function MK.yours()
	local bank = HarvestChecklistDB.bankItems
	MK.heldNow = MK.heldNow or WC.LiveValue.HeldItems(bank and bank[me()])
	local market, house = Src.Market(), MK.house()
	local out = { bags = {}, bank = {}, up = {} }
	for id, h in pairs(MK.heldNow) do
		if market.HasItem(house, id) then
			for _, key in ipairs({ "bags", "bank" }) do
				if (h[key] or 0) > 0 then out[key][#out[key] + 1] = { id = id, n = h[key] } end
			end
		end
	end
	local T = Src.Trade()
	for _, a in pairs(T and T.Listings and T.Listings() or {}) do
		local id = type(a) == "table" and a.status == "active" and a.id
		if id then out.up[id] = (out.up[id] or 0) + (a.units or 1) end
	end
	return out
end
function MK.list(place, filter, heldRow, marketRow)
	local Mk = Src.Market()
	if not Mk then return { { note = "Prices not loaded", key = "note" } }, false end
	local latest = MK.fresh()
	if not latest then return { { note = "Never read", key = "note" } }, false end
	filter = filter or "all"
	local out = {}
	-- (Yours says the newest read's cheapest alone)
	local function factsOf(id)
		local f = MK.summary[id]
		if not f then
			f = MK.latest(MK.house(), id)
			MK.summary[id] = f
		end
		return f
	end
	if filter == "all" then
		local y = MK.yours()
		-- each place a run, its worth first; the bank's as last read, its age said while it is shut
		local age = (MK.bankState() or {}).age
		for _, run in ipairs({ { "bags", "In your bags", tostring(#y.bags) },
			{ "bank", "In your bank", age and ("%d   %s"):format(#y.bank, age) or tostring(#y.bank) } }) do
			local held = y[run[1]]
			table.sort(held, function(a, b) return (factsOf(a.id).cheapest or 0) * a.n > (factsOf(b.id).cheapest or 0) * b.n end)
			if #held > 0 then
				out[#out + 1] = { heading = run[2], right = run[3], key = "head:" .. run[1] }
				for _, b in ipairs(held) do
					local r = heldRow(b.id, factsOf(b.id))
					r.key, r.name = run[1] .. ":" .. r.key, ("%s x%d"):format(r.name, b.n)
					out[#out + 1] = r
				end
			end
		end
		local up = {}
		for id, n in pairs(y.up) do up[#up + 1] = { id = id, n = n } end
		table.sort(up, function(a, b) return a.id < b.id end)
		if #up > 0 then
			out[#out + 1] = { heading = "On the house", right = tostring(#up), key = "head:up" }
			for _, a in ipairs(up) do
				local r = heldRow(a.id, factsOf(a.id))
				r.key, r.name = "up:" .. r.key, ("%s x%d"):format(r.name, a.n)
				out[#out + 1] = r
			end
		end
		if #out == 0 then out[1] = { note = "None of yours read", key = "note" } end
		return out, false, ("%s   %s"):format(MK.house(), MK.ago(latest.taken))
	end
	-- Keep the previous rows if the new view outlasts the press slice.
	if not MK.queue then MK.queue = Mk.Items(MK.house()) end
	local made = MK.made[filter]
	if not made and marketRow and Store.sliceLeft() then
		if MK.work(place, filter, marketRow) then made = MK.made[filter] end
	end
	if not made then
		return MK.staleMade and MK.staleMade[filter], true
	end
	return made, false, ("%s   %s"):format(MK.house(), MK.ago(latest.taken))
end

MK.work = WC.Perf.Wrap("Compendium market read", MK.work)
