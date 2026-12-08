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
	local f = { up = 0, house = house }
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
function MK.facts(house, id, withReads)
	local Mk, f = Src.Market(), MK.latest(house, id)
	local lows, from = {}, (f.read or time()) - MK.USUAL_DAYS * 86400
	local reads = withReads and {} or nil
	local series = Mk.Series(house, id)
	for _, r in ipairs(series) do
		if reads then reads[#reads + 1] = { t = r.taken, low = r.low > 0 and r.low or nil, gone = r.gone } end
		if r.taken >= from and r.low > 0 then lows[#lows + 1] = r.low end
	end
	f.reads, f.count = reads, #series
	table.sort(lows)
	if #lows > 0 then
		f.usualLo = lows[math.floor((#lows - 1) * 0.25) + 1]
		f.usualHi = lows[math.floor((#lows - 1) * 0.75) + 1]
	end
	local ev = Mk.Evidence(house, id)
	f.perDay = ev and ev.perDay
	return f
end
-- a read's age, as every page says one
MK.ago = S.Ago
-- an item's price facts as the preview's rows, a label and its value each (UI.factRows). They are
-- the preview's own, made from the item's facts when it is drawn, never a row's words as well (a
-- Market row carried them too and the preview said them twice, the player's photo, 2026-12-05).
function MK.priceRows(f, checking)
	local out = {}
	if f.cheapest then out[#out + 1] = { checking and "Last scan" or "Cheapest", ("%s   %d up"):format(money(f.cheapest), f.up) }
	elseif f.read then out[#out + 1] = { checking and "Last scan" or "Cheapest", "No buyout seen" } end
	if f.usualLo then out[#out + 1] = { "Usual", ("%s to %s"):format(money(f.usualLo), money(f.usualHi)) } end
	if f.perDay then out[#out + 1] = { "Leaves", f.perDay >= 1 and ("%d a day"):format(math.floor(f.perDay + 0.5)) or "under 1 a day" } end
	if f.read then out[#out + 1] = { "Read", ("%s   %s"):format(f.house, MK.ago(f.read)) } end
	return out
end
-- every item of the house's history made into facts, a few milliseconds a frame; true once all are
function MK.work()
	if not MK.queue or MK.qi > #MK.queue then return false end
	if not (nav:Top().place.set == "market") then return false end
	local house = MK.house()
	while MK.qi <= #MK.queue and not spent() do
		local id = MK.queue[MK.qi]
		MK.summary[id] = MK.facts(house, id)
		MK.qi = MK.qi + 1
	end
	return MK.qi > #MK.queue
end
-- the market's reader (the page's one status, L): a Market list other than Yours waits on every
-- item's facts
L.reader({ words = "Reading the market",
	pending = function(ent)
		return ent.place.set == "market" and (ent.filter or "all") ~= "all" and Src.Market() ~= nil and MK.queue ~= nil and MK.qi <= #MK.queue
	end,
	progress = function() return MK.qi - 1, MK.queue and #MK.queue or 0 end, work = function() return MK.work() end })
-- the reads changed (a new scan or snapshot): every item's facts made again when next asked
function MK.fresh()
	local Mk = Src.Market()
	local latest = Mk and Mk.Latest(MK.house())
	local at = latest and latest.taken
	if MK.at ~= at then MK.at, MK.summary, MK.queue, MK.qi, MK.made = at, {}, nil, 1, {} end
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
-- the player's own of items the house has read, by where they are (R.ItemHeld, as the item page's Yours
-- says them): in the bags, in the bank; what is equipped never (the player's photo, 2026-12-06:
-- a pack and a quiver in bag slots, a bow in hand were listed); their auctions up
-- the bank's age as its counts are said: nil while it is open (read as it is) or never opened in
-- Harvest's records; else how long since this character last opened it
function MK.bankAge()
	local banked = bs.book.banked and bs.book.banked[me()]
	if R.BankOpen() or not banked then return nil end
	return MK.ago(banked)
end
function MK.yours()
	local out = { bags = {}, bank = {}, up = {} }
	for _, id in ipairs(MK.queue or {}) do
		local held = R.ItemHeld(id)
		if held and held.bags > 0 then out.bags[#out.bags + 1] = { id = id, n = held.bags } end
		if held and (held.bank or 0) > 0 then out.bank[#out.bank + 1] = { id = id, n = held.bank } end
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
	if not MK.queue then MK.queue, MK.qi = Mk.Items(MK.house()), 1 end
	local filter = ent.filter or "all"
	local out = {}
	local function factsOf(id)
		local f = MK.summary[id]
		if not f then
			f = MK.facts(MK.house(), id)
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
	-- every item's facts not made yet: nothing shown but the page's one status (the market's reader)
	if MK.qi <= #MK.queue then return {}, true end
	-- made once for this read of the house and this filter: a draw shows the same rows again
	local right = ("%s   %s"):format(MK.house(), MK.ago(latest.taken))
	if MK.made[filter] then return MK.made[filter].rows, false, right end
	local ids = {}
	for id, f in pairs(MK.summary) do
		local keep = filter == "every"
			or (filter == "sold" and f.perDay and f.perDay > 0)
			or (filter == "under" and f.cheapest and f.usualLo and f.cheapest < f.usualLo)
			or (filter == "over" and f.cheapest and f.usualHi and f.cheapest > f.usualHi)
		if keep then ids[#ids + 1] = id end
	end
	local S_ = MK.summary
	local function by(a, b, ka, kb)
		if ka ~= kb then return ka > kb end
		return a < b
	end
	if filter == "sold" then
		table.sort(ids, function(a, b) return by(a, b, S_[a].perDay, S_[b].perDay) end)
	elseif filter == "under" then
		table.sort(ids, function(a, b) return by(a, b, 1 - S_[a].cheapest / S_[a].usualLo, 1 - S_[b].cheapest / S_[b].usualLo) end)
	elseif filter == "over" then
		table.sort(ids, function(a, b) return by(a, b, S_[a].cheapest / S_[a].usualHi, S_[b].cheapest / S_[b].usualHi) end)
	else
		-- by name: the names the game has, each asked once (a row asks for its own as it is
		-- painted), those it has not sent after, by ID
		local named = {}
		for _, id in ipairs(ids) do named[id] = R.ItemName(id) or "\255" end
		table.sort(ids, function(a, b)
			local na, nb = named[a], named[b]
			if na ~= nb then return na < nb end
			return a < b
		end)
	end
	local byId = {}
	for _, id in ipairs(ids) do
		out[#out + 1] = MK.row(id, S_[id])
		byId[id] = out[#out]
	end
	if #out == 0 then out[1] = { note = "None", key = "note" } end
	MK.made[filter] = { rows = out, byId = byId }
	return out, false, right
end
-- the game sent an item's data: its rows in the lists made say it when next painted
function MK.arrived(id)
	for _, made in pairs(MK.made) do
		local r = made.byId[id]
		if r then r.fill = MK.fill end
	end
end


