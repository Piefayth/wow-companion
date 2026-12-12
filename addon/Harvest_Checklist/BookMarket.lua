-- Compendium market adapter (MK): live price visit/quotes, houses, latest scan summary,
-- series/chart facts, and Market list rows. All WC.Market / WC.Trade calls go via Sources.lua.
local C = HarvestChecklist
local bs = C.BookState
local Src, R = C.Sources, C.Game
local S = WC.Style
local P, L, M, nav = bs.P, bs.L, bs.M, bs.nav
local money, me, spent = bs.money, bs.me, bs.spent

-- The market (the window design, 2.1 to 2.3): what Market's reads say of an item at a house
-- (WowCompanion_Market, when loaded). An item's facts: the cheapest each and how many are up in the
-- newest read, its usual band (the middle half of its cheapest prices read over the last MK.USUAL_DAYS:
-- the reads' 25th to 75th, a fact with a definition, never a verdict), how many leave a day
-- (Market's estimate), the reads for the chart. The Market list: Yours (what the bags hold, the
-- player's auctions up), then the house's every item ordered by a stated
-- measure; every item's facts made a few milliseconds a frame (MK.work) once asked.
local MK = bs.MK
M.market = MK
MK.USUAL_DAYS = 14
MK.CHIPS = { { key = "all", name = "Yours" }, { key = "sold", name = "Most sold" }, { key = "under", name = "Under usual" },
	{ key = "over", name = "Over usual" }, { key = "every", name = "All" } }
function MK.house() local Mk = Src.Market() return Mk and Mk.Home() end
-- The visit keeps a dated observation, not a current price. Only its own answer may publish.
function MK.priceVisit(ent, refresh)
	local p, t, Mk = ent.place, Src.Trade(), Src.Market()
	local id = p.kind == "thing" and tonumber(p.key:match("^item:(%d+)$")) or p.kind == "chart" and p.item
	local house = id and t and t.LookItem and Mk and Mk.Open and Mk.Open()
	if p.kind == "chart" and not p.house then p.house = house or MK.house() end
	local q = MK.visit
	if not house or (p.house and p.house ~= house) then MK.visit = nil; return end
	if q and q.ent == ent and q.house == house and q.id == id and (not refresh or q.wait) then return end
	q = { ent = ent, house = house, id = id, wait = true }
	MK.visit, bs.listDirty = q, true
	t.LookItem(id, function(l, why)
		local M = Src.Market()
		if MK.visit ~= q or nav:Top() ~= ent or not M or M.Open() ~= house then return end
		q.wait = false
		if not why and l and l.at and l.id == id and l.house == house and not l.partial then q.look = l end
		bs.listDirty = true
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
-- an item's price facts as the preview's summary entries (Style.Summary): cheapest price leads
-- (with count up as subordinate context), usual band and daily rate follow as secondary facts,
-- and the house/age read sits as quiet trailing detail. Made from the item's facts when drawn,
-- never a row's words as well (a Market row carried them too and the preview said them twice,
-- the player's photo, 2026-12-05).
function MK.priceRows(f, checking)
	local out = {}
	if f.cheapest then out[#out + 1] = { checking and "Last scan" or "Cheapest", money(f.cheapest, true), role = "lead", sub = ("%d up"):format(f.up) }
	elseif f.read then out[#out + 1] = { checking and "Last scan" or "Cheapest", "No buyout seen", role = "lead" } end
	if f.usualLo then out[#out + 1] = { "Usual", ("%s to %s"):format(money(f.usualLo, true), money(f.usualHi, true)), role = "secondary" } end
	if f.perDay then out[#out + 1] = { "Leaves", f.perDay >= 1 and ("%d a day"):format(math.floor(f.perDay + 0.5)) or "under 1 a day", role = "secondary" } end
	if f.read then
		local prefix = f.house .. "   "
		out[#out + 1] = { "Read", prefix .. MK.ago(f.read), role = "detail", sample = prefix .. S.AGE_SAMPLE }
	end
	if #out > 0 then out.heading = "Prices" end
	return out
end
-- What each Market list but Yours reads of every item the house has history of, beyond the newest
-- read's cheapest (MK.latest): Most sold how many leave a day (Market's Evidence), Under and Over
-- usual the usual band, All its name to sort by. A list reads only its own (each read every item's
-- facts whole, a month of reads made into records an item: 28 s of slices before any list showed,
-- 2026-12-09), a few milliseconds a frame, then gathers and sorts its items and makes their rows a
-- slice at a time (WC.Sorting: sorted in the frame the read ended, 135 ms), and keeps them until
-- the house is read anew (MK.fresh).
local LISTS = {
	sold = { need = "sold", keep = function(f) return f.perDay and f.perDay > 0 end,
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
	if need == "sold" then
		local ev = Src.Market().Evidence(house, id)
		f.perDay = ev and ev.perDay
	elseif need == "usual" then
		MK.usual(f, Src.Market().Lows(house, id, usualFrom(f)))
	else
		f.name = R.ItemName(id) or "\255"
	end
end
-- the shown list's work: true as its rows are made
function MK.work()
	local ent = nav:Top()
	local filter = ent.filter or "all"
	local list = LISTS[filter]
	local q = MK.queue
	if ent.place.set ~= "market" or not list or not q or MK.made[filter] then return false end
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
		o.job, o.k, o.rows, o.byId = WC.Sorting(o.items, list.before), 1, {}, {}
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
		local r = MK.row(f.id, f)
		o.rows[#o.rows + 1], o.byId[f.id] = r, r
		o.k = o.k + 1
	end
	if #o.rows == 0 then o.rows[1] = { note = "None", key = "note" } end
	MK.made[filter], MK.making[filter] = { rows = o.rows, byId = o.byId }, nil
	return true
end
-- how far the shown list is, of twice its items: its items read, then gathered, sorted and made into rows
local function progress()
	local filter = nav:Top().filter or "all"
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
-- the market's reader (the page's one status, L): a Market list other than Yours waits on its rows
L.reader("market", { words = "Reading the market",
	pending = function(ent)
		local filter = ent.filter or "all"
		return ent.place.set == "market" and LISTS[filter] ~= nil and Src.Market() ~= nil and MK.queue ~= nil and not MK.made[filter]
	end,
	progress = progress, work = function() return MK.work() end })
-- the reads changed (a new scan or snapshot): every list made again when next asked
function MK.fresh()
	local Mk = Src.Market()
	local latest = Mk and Mk.Latest(MK.house())
	local at = latest and latest.taken
	if MK.at ~= at then MK.at, MK.summary, MK.queue, MK.reads, MK.making, MK.made = at, {}, nil, {}, {}, {} end
	return latest
end
-- an item's row, its words made when it is first painted (MK.fill): the house reads thousands of
-- items, and a row's name, icon and price words for each of them at every draw cost a frame and
-- asked the server for every unnamed item at once (2026-12-04, 7,597 items)
function MK.row(id, f)
	return { key = "item:" .. id, item = id, name = "", right = "", link = { item = id }, go = P.thing("item:" .. id),
		facts = f, fill = MK.fill }
end
function MK.fill(it)
	local f = it.facts
	local full = M.itemRow(it.item, f.cheapest and money(f.cheapest) or "none up", { item = it.item })
	it.name, it.icon, it.right = full.name, full.icon, full.right
end
-- the player's own of items the house has read, by where they are (as the item page's Yours
-- says them): in the bags, in the bank; what is equipped never (the player's photo, 2026-12-06:
-- a pack and a quiver in bag slots, a bow in hand were listed); their auctions up
-- the bank's age as its counts are said: nil while it is open (read as it is) or never opened in
-- Harvest's records; else how long since this character last opened it
function MK.bankAge()
	local banked = bs.book.banked and bs.book.banked[me()]
	if R.BankOpen() then return nil, true end
	if not banked then return nil end
	return MK.ago(banked)
end
-- What is held is asked of the game once for the house's items (WC.LiveValue.HeldItems) and kept until the bags,
-- the bank or what is equipped change (asked again at every draw, each push and pop of the Market's
-- pages asked the game about every item the house had read, 2026-12-09)
MK.heldChanged = MK.heldChanged or CreateFrame("Frame")
for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYERBANKSLOTS_CHANGED", "PLAYER_EQUIPMENT_CHANGED", "BANKFRAME_OPENED" }) do
	MK.heldChanged:RegisterEvent(event)
end
MK.heldChanged:SetScript("OnEvent", function() MK.heldNow = nil end)
function MK.yours()
	local q = MK.queue or {}
	local heldNow = MK.heldNow
	if not (heldNow and heldNow.queue == q) then
		heldNow = { queue = q, bags = {}, bank = {} }
		MK.heldNow = heldNow
		local held = WC.LiveValue.HeldItems(q)
		for _, id in ipairs(q) do
			local h = held[id]
			if h and h.bags > 0 then heldNow.bags[#heldNow.bags + 1] = { id = id, n = h.bags } end
			if h and (h.bank or 0) > 0 then heldNow.bank[#heldNow.bank + 1] = { id = id, n = h.bank } end
		end
	end
	local out = { bags = {}, bank = {}, up = {} }
	for _, k in ipairs({ "bags", "bank" }) do
		for i, b in ipairs(heldNow[k]) do out[k][i] = b end
	end
	local T = Src.Trade()
	for _, a in pairs(T and T.Listings and T.Listings() or {}) do
		local id = type(a) == "table" and a.status == "active" and a.id
		if id then out.up[id] = (out.up[id] or 0) + (a.units or 1) end
	end
	return out
end
function MK.list(ent)
	local Mk = Src.Market()
	if not Mk then return { { note = "Prices not loaded", key = "note" } }, false end
	local latest = MK.fresh()
	if not latest then return { { note = "Never read", key = "note" } }, false end
	if not MK.queue then MK.queue = Mk.Items(MK.house()) end
	local filter = ent.filter or "all"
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
		local age = MK.bankAge()
		for _, run in ipairs({ { "bags", "In your bags", tostring(#y.bags) },
			{ "bank", "In your bank", age and ("%d   %s"):format(#y.bank, age) or tostring(#y.bank) } }) do
			local held = y[run[1]]
			table.sort(held, function(a, b) return (factsOf(a.id).cheapest or 0) * a.n > (factsOf(b.id).cheapest or 0) * b.n end)
			if #held > 0 then
				out[#out + 1] = { heading = run[2], right = run[3], key = "head:" .. run[1] }
				for _, b in ipairs(held) do
					local r = MK.row(b.id, factsOf(b.id))
					MK.fill(r)
					r.fill = nil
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
				local r = MK.row(a.id, factsOf(a.id))
				MK.fill(r)
				r.fill = nil
				r.key, r.name = "up:" .. r.key, ("%s x%d"):format(r.name, a.n)
				out[#out + 1] = r
			end
		end
		if #out == 0 then out[1] = { note = "None of yours read", key = "note" } end
		return out, false, ("%s   %s"):format(MK.house(), MK.ago(latest.taken))
	end
	-- its rows not made yet: nothing shown but the page's one status (the market's reader)
	local made = MK.made[filter]
	if not made then return {}, true end
	return made.rows, false, ("%s   %s"):format(MK.house(), MK.ago(latest.taken))
end
-- the game sent an item's data: its rows in the lists made say it when next painted
function MK.arrived(id)
	for _, made in pairs(MK.made) do
		local r = made.byId[id]
		if r then r.fill = MK.fill end
	end
end

MK.work, MK.list = WC.Perf.Wrap("Compendium market read", MK.work), WC.Perf.Wrap("Compendium market list", MK.list)
