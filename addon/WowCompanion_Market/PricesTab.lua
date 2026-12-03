-- The Prices tab in the Companion window (with the Agent loaded): an item's price
-- history and what to do about it, from the replicate scans of the player's
-- faction's house ("home") and the neutral one (Market.lua), and Blizzard's
-- hourly snapshots of both, newer than any scan unless one was just taken.
-- First, what is moving at home: the last DAY against the days before it,
-- each a test (Stats.lua) on sales, where a sale is a price a scan saw units
-- leave at (one buyer taking twenty is one sale, not twenty):
--   Selling more: the rate of sales up. Rising, Falling: the prices they left
--     at up or down. Each shown only when kept by Benjamini-Hochberg at a false
--     discovery rate of Q over every item tested (of a list of ten, about one
--     may still be chance), most certain first.
--   Drying up (untested: a count, not a sample): the stock now at most DRY of
--     the scan before, still selling; by the units gone.
--   Every sale an estimate: units gone were bought or cancelled.
--   Between houses: listings at one house under what the other's proven price
--     nets after that house's cut (WC.Market.Cut), both ways, as many as sell
--     there in SELL_DAYS.
--   Spiked: those that would be a deal only at the other house's price now,
--     above its normal one. Shown so they are not mistaken for deals; no Buy.
-- The proven price (WC.Market.Evidence) is the lower of the lowest listed and
-- the normal price, with at least WC.Market.MIN_DAYS covered and the typical
-- price of the units seen leaving at that price or above. Less history than that is no deal.
--   In your bags: what the player holds that has history, to chart.
-- A row of views along the top, one a kind (the d-pad's left and right), each a
-- list page: its best SHOWN as rows, the heading counting the rest; beside them
-- the chosen one's chart (PriceChart.lua) and
-- numbers; at the foot Buy (secure: buying needs the player's press,
-- WCPriceBuy). New scans are taken up as Market saves them (MARKET_SCAN).
if not (WC.Companion and WC.Companion.AddTab) then return end

local S = WC.Style
local M = WC.Module("PricesTab")
local LIST, HEAD = 250, 30
local MIN = 10 -- copper a deal must make per item to be listed
local SHOWN = 40 -- rows a view draws
local SELL_DAYS = 3 -- buy no more than sells in this many days
local function money(c) return C_CurrencyInfo.GetCoinTextureString(math.max(0, math.floor(c))) end
local DAY = 86400
local Q, DRY, FEW = 0.1, 0.5, 3 -- FEW: the stock before that drying is measured from
local KINDS = {
	{ key = "selling", view = "Selling", title = "Selling more than usual" },
	{ key = "rising", view = "Rising", title = "Going up" },
	{ key = "falling", view = "Falling", title = "Going down" },
	{ key = "drying", view = "Drying", title = "Stock drying up" },
	{ key = "houses", view = "Houses", title = "Between houses" },
	{ key = "spike", view = "Spikes", title = "Spiked, not deals" },
	{ key = "bags", view = "Bags", title = "In your bags" },
}
local views, view, picked, chosenRow = nil, 1, {}, nil -- the row of views, the one shown, each one's chosen
local page, list, content, detail, rows
local sections, byKey, chosen = {}, {}, nil
local thin = 0 -- items judged that had too little history
local home, neutral -- the scans read
local span -- the home house's times split for trends: { newest, from (the last day starts after it), first, prev (the scan before the newest) }, nil with too few scans
local function clearSections() for _, k in ipairs(KINDS) do sections[k.key] = {} end end
clearSections()

local function percent(house) return math.floor(WC.Market.Cut(house) * 100 + 0.5) end

-- The work, spread over frames so the history of every item never stalls the
-- game: one worker (an OnUpdate, BUDGET ms of a frame at most, resting in a
-- fight) judges what the bags hold, then each item of the newest scans once, then
-- settles the trends, a frame each. The view shown is sorted and drawn at most once a
-- second, only while the tab is shown (the bags as soon as they are judged). It
-- starts at login (M:Enable), so the tab opens on ready data: the player's save
-- (7,500 items over 63 scans) is 2.6 s of work in about 1,200 frames (Lua 5.1,
-- 2026-12-02). Scans done are kept: reopening the tab on the same scans judges
-- only the bags again.
local BUDGET = 2 -- ms a frame
local todo, dirty, unsorted = {}, false, {} -- unsorted: [kind] = true
-- what the bags hold, { id, count }, not yet judged, and the entries of those
-- judged, which replace the Bags view's when the last is
local bagsLeft, bagsNew = {}, {}
local worker = CreateFrame("Frame")
worker:Hide()

-- a scan's listings of an item ("count,buyout,band;...", the buyout
-- the whole stack's) as the stock at each price, the lowest price and all
-- the stock
local function listings(scan, id)
	local raw = scan and scan.items[id]
	if not raw then return nil end
	local at, low, all = {}, nil, 0
	for count, buyout in raw:gmatch(WC.Market.LISTING) do
		count, buyout = tonumber(count), tonumber(buyout)
		if count > 0 and buyout > 0 then
			local each = math.floor(buyout / count)
			at[each] = (at[each] or 0) + count
			all = all + count
			if not low or each < low then low = each end
		end
	end
	if low then return at, low, all end
end
-- the stock at most limit each as tiers, cheapest first: a tier is all the
-- stock at one price, what one press of Buy takes
local function tiersUnder(at, limit)
	local tiers, n, cost = {}, 0, 0
	for each, count in pairs(at) do
		if each <= limit then
			tiers[#tiers + 1] = { each = each, n = count }
			n, cost = n + count, cost + each * count
		end
	end
	if n == 0 then return nil end
	table.sort(tiers, function(a, b) return a.each < b.each end)
	return tiers, n, cost
end

local function add(e)
	byKey[e.key] = e
	local sec = sections[e.kind]
	sec[#sec + 1] = e
	dirty, unsorted[e.kind] = true, true
end

-- The price an item can be counted on to sell at in a house, and its evidence.
local function proven(house, id, low)
	local ev = WC.Market.Evidence(house, id)
	if not ev or ev.days < WC.Market.MIN_DAYS then
		thin = thin + 1
		return nil
	end
	local sell = math.min(low, ev.normal)
	if not ev.sold or ev.sold < sell or ev.perDay <= 0 then return nil, ev end
	return sell, ev
end

-- tiers, cheapest first, cut to the units that sell in SELL_DAYS
local function capped(tiers, ev)
	local most = math.ceil(ev.perDay * SELL_DAYS)
	local out, n, cost = {}, 0, 0
	for _, t in ipairs(tiers) do
		local take = math.min(t.n, most - n)
		if take <= 0 then break end
		out[#out + 1] = { each = t.each, n = take }
		n, cost = n + take, cost + t.each * take
	end
	return out, n, cost
end

local function stock(scan, id)
	local _, _, all = listings(scan, id)
	return all or 0
end

-- the trends' candidates, { p, t (what trends found) }, kept until every item is
-- tested; only those kept become entries. done: the trends settled.
local TRENDS = { "selling", "rising", "falling" }
local tests, done = {}, 0
local function clearTests()
	tests, done = { selling = {}, rising = {}, falling = {} }, 0
end
clearTests()
local function settled() return done == #TRENDS end

-- an entry of a trend from what trends found
local function entry(kind, t)
	local e = {}
	for k, v in pairs(t) do e[k] = v end
	e.kind, e.key = kind, kind .. ":" .. t.id
	return e
end

-- what moved at home in the last day, against the days before; is: the stock
-- listed now
local function trends(id, is)
	local h = home.house
	local now = { sales = 0, units = 0, at = {} }
	local before = { sales = 0, units = 0, at = {} }
	local listed = false
	for _, r in ipairs(WC.Market.Series(h, id)) do
		local side = r.taken > span.from and now or r.taken > span.first and before or nil
		if r.taken <= span.from and r.low > 0 then listed = true end
		-- the first scan's sales were before the span began
		if side then
			for each, units in pairs(r.left) do
				side.sales, side.units = side.sales + 1, side.units + units
				side.at[each] = (side.at[each] or 0) + 1
			end
		end
	end
	if not listed then return end
	local nowTime, beforeTime = span.newest - span.from, span.from - span.first
	local t = { id = id, house = h, taken = home.taken, nowGone = now.units, nowSales = now.sales,
		nowRate = now.units / nowTime * DAY, thenRate = before.units / beforeTime * DAY,
		now = now.sales > 0 and WC.Stats.Middle(now.at, now.sales) or nil,
		before = before.sales > 0 and WC.Stats.Middle(before.at, before.sales) or nil }
	local function candidate(kind, p)
		tests[kind][#tests[kind] + 1] = { p = p, t = t }
	end
	if now.sales + before.sales > 0 then
		candidate("selling", WC.Stats.Rate(now.sales, nowTime, before.sales, beforeTime))
	end
	if now.sales > 0 and before.sales > 0 then
		candidate("rising", WC.Stats.Shift(now.at, before.at))
		candidate("falling", WC.Stats.Shift(before.at, now.at))
	end
	if span.prev and now.units > 0 then
		local was = stock(span.prev, id)
		if was >= FEW and is <= was * DRY then
			local e = entry("drying", t)
			e.was, e.is, e.gain = was, is, now.units
			add(e)
		end
	end
end

-- every item tested: the next trend's kept, most certain first
local function settle()
	done = done + 1
	local kind = TRENDS[done]
	for _, c in ipairs(WC.Stats.Discoveries(tests[kind], math.max(1, #tests[kind]), Q)) do
		local e = entry(kind, c.t)
		e.p, e.gain = c.p, -c.p
		add(e)
	end
	dirty = true
end

local function judge(id)
	local here, hereLow, hereAll = listings(home, id)
	if span then trends(id, hereAll or 0) end
	local there, thereLow = listings(neutral, id)
	if not (here and there) then return end
	for _, w in ipairs({ { neutral, there, home, hereLow }, { home, here, neutral, thereLow } }) do
		local from, listed, to, low = w[1], w[2], w[3], w[4]
		local sell, ev = proven(to.house, id, low)
		if sell then
			local cut = 1 - WC.Market.Cut(to.house)
			local net = math.floor(sell * cut)
			local tiers = tiersUnder(listed, net - MIN)
			local taken = math.min(from.taken, to.taken)
			if tiers then
				local n, cost
				tiers, n, cost = capped(tiers, ev)
				add({ kind = "houses", key = "houses:" .. from.house .. ":" .. id, id = id,
					house = from.house, to = to.house, taken = taken, tiers = tiers, ev = ev,
					tier = 1, n = n, cost = cost, sells = sell, net = net, limit = net - MIN, gain = n * net - cost })
			elseif low > sell and tiersUnder(listed, math.floor(low * cut) - MIN) then
				add({ kind = "spike", key = "spike:" .. from.house .. ":" .. id, id = id,
					house = from.house, to = to.house, taken = taken, now = low, ev = ev, gain = low - ev.normal })
			end
		end
	end
end

-- a deal's name and link, asked of the game the first time it is drawn
local asked = {}
local function named(e)
	if not e.name then
		e.name, e.link = C_Item.GetItemInfo(e.id)
		if not e.name and not asked[e.id] then
			asked[e.id] = true
			C_Item.RequestLoadItemDataByID(e.id)
		end
	end
	return e.link or e.name or ("item " .. e.id)
end

-- a held item, shown when either house has its history, worth most first
local function judgeBag(b)
	local ev = WC.Market.Evidence(WC.Market.Home(), b.id)
	local other = WC.Market.Evidence(WC.Market.Neutral(), b.id)
	if ev or other then
		bagsNew[#bagsNew + 1] = { kind = "bags", key = "bags:" .. b.id, id = b.id, count = b.count, ev = ev,
			other = other, gain = b.count * (ev or other).normal }
	end
end
local draw

local function step()
	if InCombatLockdown() then return end
	local stop = debugprofilestop() + BUDGET
	-- the bags first, the fewest, drawn at once when done
	if #bagsLeft > 0 then
		while #bagsLeft > 0 and debugprofilestop() < stop do
			judgeBag(table.remove(bagsLeft))
		end
		if #bagsLeft == 0 then
			for _, e in ipairs(sections.bags) do byKey[e.key] = nil end
			sections.bags = {}
			for _, e in ipairs(bagsNew) do add(e) end
			draw()
		end
		return
	end
	-- every item judged: the trends settled, each in a frame of its own
	if #todo == 0 then settle() return end
	while #todo > 0 and debugprofilestop() < stop do
		local id = todo[#todo]
		todo[#todo] = nil
		judge(id)
	end
end

-- the progress bar, kept by the worker every frame it runs (cheap: a value
-- and a line), shown while there is work and gone when it is done
local total, bar = 0, nil
local function progress()
	if not bar then return end
	local left = #todo
	bar:SetShown(left > 0 and total > 0)
	if left > 0 and total > 0 then
		bar.fill:SetValue(total - left)
		bar.text:SetText(("Checking %s of %s items"):format(BreakUpLargeNumbers(total - left), BreakUpLargeNumbers(total)))
	end
end

local drawDetail, lastDraw = nil, 0
-- each a span of WC.Perf's, so a spike says which
local work = WC.Perf.Wrap("Prices work", function() step() progress() end)
local redraw = WC.Perf.Wrap("Prices draw", function() draw() end)
worker:SetScript("OnUpdate", function(self)
	if not settled() or #bagsLeft > 0 then work() end
	if dirty and GetTime() - lastDraw >= 1 then redraw() end
	if settled() and #bagsLeft == 0 and not dirty then self:Hide() end
end)

-- a name asked for has come: the rows show it at the next draw
local function loaded(id)
	if not asked[id] then return end
	asked[id] = nil
	dirty = true
	worker:Show()
end

-- what the bags hold, judged by the worker
local function readBags()
	local held = {}
	for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info then held[info.itemID] = (held[info.itemID] or 0) + info.stackCount end
		end
	end
	bagsLeft, bagsNew = {}, {}
	for id, count in pairs(held) do bagsLeft[#bagsLeft + 1] = { id = id, count = count } end
	worker:Show()
end

-- the newest scans, started over only when one is new
local why
local function check()
	why = nil
	local h, n = WC.Market.Latest(WC.Market.Home()), WC.Market.Latest(WC.Market.Neutral())
	if not (h or n) then
		why = "No scan saved yet. At the auction house, run Auctionator's Full Scan with Replicate Scan on."
	end
	if h == home and n == neutral then
		readBags()
		draw()
		return
	end
	home, neutral, span = h, n, nil
	clearSections()
	clearTests()
	byKey, todo, thin = {}, {}, 0
	readBags()
	if h then
		local times, scans = WC.Market.Times(h.house), WC.Market.Scans(h.house)
		local newest, at = times[#times], #times
		while at > 1 and times[at] > newest - DAY do at = at - 1 end
		-- a scan before the last day, and one before that to measure from
		if at > 1 and times[at] <= newest - DAY then
			span = { newest = newest, from = times[at], first = times[1],
				prev = #scans > 1 and scans[#scans - 1] or nil }
		end
		local seen = {}
		for id in pairs(h.items) do seen[id] = true todo[#todo + 1] = id end
		if span then
			for _, id in ipairs(WC.Market.Items(h.house)) do
				if not seen[id] then seen[id] = true todo[#todo + 1] = id end
			end
		end
	end
	total = #todo
	if bar then bar.fill:SetMinMaxValues(0, math.max(1, total)) end
	worker:Show()
	draw()
end

-- The press on Buy: the chosen deal's next tier, at the house it is listed
-- at, one press a tier. A commodity is bought cheapest first, so asking for a
-- tier's count buys that tier, only while each is within the deal's limit
-- (WC.Trade.Buy); dearer, nothing is bought and it says why. Then the next tier
-- is shown for the next press.
local buying -- the deal whose tier the house is pricing or buying
function WCPriceBuy()
	local e = chosen and byKey[chosen]
	if not (e and e.tiers) then WC.Say("Pick a deal in the Prices tab first.") return end
	if buying then WC.Say("Still buying the last one.") return end
	if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
		WC.Say(("Open the %s auction house first."):format(e.house))
		return
	end
	if WC.Market.Open() ~= e.house then
		WC.Say(("That one is listed at the %s auction house."):format(e.house))
		return
	end
	local t = e.tiers[e.tier]
	if not t then WC.Say("Every listing of that deal has been tried.") return end
	local info = C_AuctionHouse.GetItemKeyInfo(C_AuctionHouse.MakeItemKey(e.id))
	if not info then
		WC.Say("The auction house is still loading that item; press again.")
		return
	end
	if not info.isCommodity then
		WC.Say(("%s is not a commodity: Buy cannot buy it yet."):format(e.link or e.name or e.id))
		return
	end
	-- the house's answer ends the tier; its closing leaves the tier for the next visit
	buying = WC.Trade.Buy(e.id, t.n, e.limit, function(ok)
		buying = nil
		if ok ~= nil then e.tier = e.tier + 1 end
		draw()
	end) and e
	draw()
end

-- only the lit row and the details change
local function choose(key)
	if chosen == key then return end
	chosen = key
	for _, b in ipairs(rows.rows) do
		b:SetChosen(b.entry ~= nil and b.entry.key == key)
		if b.entry and b.entry.key == key then chosenRow = b end
	end
	drawDetail()
end

local note -- what an empty view says
local FACTS = 5
local function setView(i)
	picked[view] = chosen
	view = (i - 1) % #KINDS + 1
	chosen = picked[view]
	draw()
end

local function build(p)
	local names = {}
	for i, k in ipairs(KINDS) do names[i] = k.view end
	views = WC.Window.Views(p, names, setView)
	local parts = S.ListPage(views.body, LIST, HEAD, function() draw() end)
	list, content, detail = parts.list, parts.content, parts.detail
	rows = S.List(content, function(e) choose(e.key) end)
	note = S.Font(content, "GameFontHighlightSmall", S.DIM)
	note:SetPoint("TOPLEFT", 14, -6)

	S.DetailHead(detail)
	S.DetailFacts(detail, FACTS, function(label, i, value)
		label:SetPoint("BOTTOMLEFT", detail, "BOTTOMLEFT", 0, 38 + (FACTS - i) * 20)
		value:SetWordWrap(false)
	end)

	detail.chart = WC.PriceChart(detail)
	detail.chart:SetPoint("TOPLEFT", detail.state, "BOTTOMLEFT", 0, -8)
	detail.chart:SetPoint("BOTTOMRIGHT", detail, "BOTTOMRIGHT", -4, 42 + FACTS * 20)

	-- the progress bar beside Buy: bronze fill in the bark rim
	bar = CreateFrame("Frame", nil, detail)
	bar:SetPoint("BOTTOMLEFT", 142, 4)
	bar:SetPoint("BOTTOMRIGHT", -6, 4)
	bar:SetHeight(20)
	bar.fill = CreateFrame("StatusBar", nil, bar)
	bar.fill:SetAllPoints()
	bar.fill:SetStatusBarTexture("Interface/TargetingFrame/UI-StatusBar")
	bar.fill:SetStatusBarColor(unpack(S.BRONZE))
	bar.fill:SetMinMaxValues(0, math.max(1, total))
	local back = bar.fill:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(0, 0, 0, 0.45)
	local rim = CreateFrame("Frame", nil, bar)
	rim:SetAllPoints()
	rim:SetFrameLevel(bar.fill:GetFrameLevel() + 2)
	S.BarkRim(rim, -1, -1, -1, -1)
	bar.text = S.Font(rim, "GameFontHighlightSmall")
	bar.text:SetPoint("CENTER")
	bar.text:SetJustifyH("CENTER")
	progress()

	-- Buy: a secure macro button (built out of combat), cross bound to it
	-- while the cursor is on it
	WC.AfterCombat(function()
		local b = S.MacroButton(detail, "WCPriceBuyButton", "Buy", "/run WCPriceBuy()")
		b:SetPoint("BOTTOMLEFT", -2, 0)
		WC.MarkFocusable(b)
		detail.buy = b
		draw()
	end)
end

local function history(ev)
	local rate = ev.perDay >= 1 and ("about %d a day"):format(ev.perDay + 0.5) or "under 1 a day"
	return money(ev.normal) .. S.GREY .. "  normal; sells near " .. "|r" .. (ev.sold and money(ev.sold) or "unknown")
		.. S.GREY .. (", %s, seen over %.1f days|r"):format(rate, ev.days)
end
local function ago(taken)
	local mins = math.floor((time() - taken) / 60)
	return mins < 60 and (mins .. " min ago") or mins < 1440 and (math.floor(mins / 60) .. " h ago")
		or (math.floor(mins / 1440) .. " days ago")
end
local function nextTier(e)
	local t = e.tiers[e.tier]
	if t and buying == e then
		return S.WHITE .. ("Buying %d at %s each..."):format(t.n, money(t.each)) .. "|r"
	elseif t then
		return S.WHITE .. ("%d at %s each"):format(t.n, money(t.each)) .. "|r"
			.. S.GREY .. ("  price %d of %d|r"):format(e.tier, #e.tiers)
	end
	return S.GREY .. "every price tried|r"
end

-- what a view says when it is empty
local function emptyNote(kind, left)
	if why then return why end
	if kind == "selling" or kind == "rising" or kind == "falling" or kind == "drying" then
		if not home then return "Needs a scan of the " .. UnitFactionGroup("player") .. " house." end
		if not span then return "Needs scans of the " .. home.house .. " house more than a day apart." end
		if not settled() then return "Nothing yet; still checking." end
		if kind == "drying" then return "Nothing drying up on the newest scan." end
		return ("Nothing certain enough among %s items tested."):format(BreakUpLargeNumbers(#(tests[kind] or {})))
	end
	if kind == "spike" then return "None on the newest scans." end
	if kind == "bags" then
		return #bagsLeft > 0 and "Nothing yet; still checking." or "Nothing in your bags has price history."
	end
	if not neutral then return "Needs a replicate scan at a neutral house (Booty Bay, Gadgetzan, Everlook)." end
	if not home then return "Needs a scan of the " .. UnitFactionGroup("player") .. " house." end
	if left > 0 then return "Nothing yet; still checking." end
	if thin > 0 then
		return ("Nothing proven. %s items have under %d day of history."):format(BreakUpLargeNumbers(thin), WC.Market.MIN_DAYS)
	end
	return "Nothing worth moving on the newest scans."
end

-- how sure a trend is: 1 - p, as the player reads it
local function sure(p)
	return S.GOOD .. (p < 0.001 and ">99.9%" or ("%.1f%%"):format((1 - p) * 100)) .. " sure|r"
end

local function rowLines(e)
	named(e)
	local name = e.name or ("item " .. e.id)
	if e.kind == "houses" then
		return name, S.GOOD .. "+" .. money(e.gain) .. "|r" .. S.GREY .. (" for %d, %s to %s|r"):format(e.n, e.house, e.to)
	end
	if e.kind == "selling" then
		return name, sure(e.p) .. S.GREY .. ("  %d sold in a day, %.1f a day before"):format(e.nowGone, e.thenRate) .. "|r"
	end
	if e.kind == "rising" or e.kind == "falling" then
		local pct = math.floor((e.now / e.before - 1) * 100 + 0.5)
		return name, sure(e.p) .. "  " .. (pct > 0 and "+" or "") .. pct .. "%" .. S.GREY .. "  sold at " .. money(e.now) .. ", was " .. money(e.before) .. "|r"
	end
	if e.kind == "drying" then
		return name, S.GREY .. ("%d listed, %d the scan before"):format(e.is, e.was) .. "|r"
	end
	if e.kind == "bags" then
		return name, S.GREY .. ("x%d, normal "):format(e.count) .. money((e.ev or e.other).normal) .. "|r"
	end
	return name, S.GREY .. "now " .. money(e.now) .. ", normal " .. money(e.ev.normal) .. "|r"
end

draw = function()
	lastDraw, dirty = GetTime(), false
	if not (page and page:IsVisible()) then return end
	views:Paint(view)
	local k, left = KINDS[view], #todo
	local sec = sections[k.key]
	-- only the view shown is sorted, each the first time it is drawn after a change
	if unsorted[k.key] then
		table.sort(sec, function(a, b)
			if a.gain ~= b.gain then return a.gain > b.gain end
			return a.key < b.key
		end)
		unsorted[k.key] = nil
	end
	local head = k.title .. S.GREY .. "  " .. (#sec > SHOWN
		and ("best %d of %s"):format(SHOWN, BreakUpLargeNumbers(#sec)) or #sec) .. "|r"
	if left > 0 then head = head .. ("  %s%d to check|r"):format(S.GREY, left) end
	list.header:SetText(head)
	local found = chosen and byKey[chosen]
	if not (found and found.kind == k.key) then found = sec[1] end
	chosen, chosenRow = found and found.key, nil
	note:SetShown(#sec == 0)
	if #sec == 0 then
		note:SetWidth(math.max(1, content:GetWidth() - 28))
		note:SetText(emptyNote(k.key, left))
	end
	local showing = math.min(#sec, SHOWN)
	for i = 1, showing do
		local e = sec[i]
		local b = rows:Row(i)
		b.entry = e
		b:SetLines(rowLines(e))
		b:SetChosen(e == found)
		if e == found then chosenRow = b end
	end
	content:SetHeight(math.max(1, -rows:Lay(showing, 0, 2)))
	drawDetail()
end

drawDetail = function()
	local left = #todo
	detail:HideFacts()
	local e = chosen and byKey[chosen]
	detail:ShowHead(e ~= nil)
	detail.chart:SetShown(e ~= nil)
	-- a secure button: shown or hidden only out of a fight
	if detail.buy and not InCombatLockdown() then detail.buy:SetShown(e ~= nil and e.tiers ~= nil) end
	if not e then
		detail.empty:SetText(why or (left > 0 and "Nothing yet; still checking." or "Nothing on the newest scans."))
		return
	end
	detail.title:SetText(named(e))
	detail.chart:Plot(e.id)
	if e.kind == "houses" then
		detail.state:SetText(S.GREY .. ("Buy at %s, sell at %s; scanned %s|r"):format(e.house, e.to, ago(e.taken)))
		detail:Fact(1, "Next", nextTier(e))
		detail:Fact(2, "Buying", S.WHITE .. e.n .. "|r" .. S.GREY .. "  for " .. money(e.cost) .. ", from " .. money(e.tiers[1].each) .. " each|r")
		detail:Fact(3, "Sells for", money(e.sells) .. S.GREY .. ("  each; nets %s after %d%%|r"):format(money(e.net), percent(e.to)))
		detail:Fact(4, "History", history(e.ev))
		detail:Fact(5, "You make", S.GOOD .. money(e.gain) .. "|r" .. S.GREY .. ("  if these sell, about %d days' sales|r"):format(SELL_DAYS))
	elseif e.kind == "selling" or e.kind == "rising" or e.kind == "falling" or e.kind == "drying" then
		detail.state:SetText(S.GREY .. ("%s house, the last day against the %.1f days before; scanned %s. Estimates: units gone were bought or cancelled.|r")
			:format(e.house, (span.from - span.first) / DAY, ago(e.taken)))
		detail:Fact(1, "Sold", S.WHITE .. e.nowGone .. "|r" .. S.GREY .. (" units in %d sales in the last day; %.1f units a day before|r"):format(e.nowSales, e.thenRate))
		detail:Fact(2, "Sold at", (e.now and money(e.now) or "nothing") .. S.GREY .. "  now (the middle sale), " .. "|r"
			.. (e.before and money(e.before) or "nothing") .. S.GREY .. " before|r")
		if e.was then detail:Fact(3, "Stock", S.WHITE .. e.is .. "|r" .. S.GREY .. (" listed; %d the scan before|r"):format(e.was)) end
		local ev = WC.Market.Evidence(e.house, e.id)
		if ev then detail:Fact(e.was and 4 or 3, "History", history(ev)) end
	elseif e.kind == "spike" then
		detail.state:SetText(S.GREY .. ("%s is far over normal: no deal from %s; scanned %s|r"):format(e.to, e.house, ago(e.taken)))
		detail:Fact(1, "Now", money(e.now) .. S.GREY .. "  the lowest at " .. e.to .. "|r")
		detail:Fact(2, "History", history(e.ev))
	else
		detail.state:SetText(S.GREY .. ("You have %d|r"):format(e.count))
		local n = 0
		for _, h in ipairs({ { WC.Market.Home(), e.ev }, { WC.Market.Neutral(), e.other } }) do
			if h[2] then
				n = n + 1
				detail:Fact(n, h[1], history(h[2]))
			end
		end
	end
	if detail.buy and e.tiers then
		local t = e.tiers[e.tier]
		detail.buy:SetLabel(t and ("Buy %d"):format(t.n) or "Buy")
	end
end

-- The work starts once the player is logged in (the saved scans are loaded, the
-- faction known). Enable runs a frame after this file loads, which at a login or
-- reload is after PLAYER_ENTERING_WORLD has fired: listening for it, the work
-- began only when the tab was first opened (2026-12-02).
function M:Enable()
	self:Event("ITEM_DATA_LOAD_RESULT", function(_, id) loaded(id) end)
	self:On("MARKET_SCAN", function() check() end)
	if IsLoggedIn() then check() else self:Event("PLAYER_LOGIN", function() check() end) end
	self:Event("BAG_UPDATE_DELAYED", function()
		if page and page:IsVisible() then
			readBags()
			draw()
		end
	end)
end

WC.Companion.AddTab("Prices", function(p)
	page = p
	build(p) -- while hidden, where making frames costs the cursor nothing
	-- Square buys the chosen deal's next tier, as Square posts on the Auction tab: the Buy
	-- button in the details is the mouse's, out of the controller cursor's reach
	local function buyable()
		local e = chosen and byKey[chosen]
		return e and e.tiers and e.tiers[e.tier] and e
	end
	p.pad = {
		spot = detail,
		step = function(dir) setView(view + dir) end,
		first = function() return chosenRow end,
		squareButton = function() return buyable() and "WCPriceBuyButton" or nil end,
		squareLabel = function()
			local e = buyable()
			return e and ("Buy %d"):format(e.tiers[e.tier].n) or nil
		end,
	}
	p:HookScript("OnShow", WC.Perf.Wrap("Prices open", function() check() end))
end)
