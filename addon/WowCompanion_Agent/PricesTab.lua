-- The Prices tab in the Companion window: an item's price history and what to
-- do about it, from the replicate scans of the player's faction's house
-- ("home") and the neutral one (WC.Market, Market.lua).
--   Between houses: listings at one house under what the other's proven price
--     nets after that house's cut (WC.Market.Cut), both ways, as many as sell
--     there in SELL_DAYS.
--   Spiked: those that would be a deal only at the other house's price now,
--     above its normal one. Shown so they are not mistaken for deals; no Buy.
-- The proven price (WC.Market.Evidence) is the lower of the lowest listed and
-- the normal price, with at least MIN_SCANS scans behind it and the typical
-- price of the units seen leaving at that price or above. Less history than that is no deal.
--   In your bags: what the player holds that has history, to chart.
-- A list page: each kind its section, its best SHOWN as rows, the heading
-- counting the rest; beside them the chosen one's chart (PriceChart.lua) and
-- numbers; at the foot Buy (secure: buying needs the player's press,
-- WCPriceBuy). New scans are taken up as Market saves them (MARKET_SCAN).
if not (WC.Companion and WC.Companion.AddTab) then return end

local S = WC.Style
local M = WC.Module("PricesTab")
local LIST, HEAD = 250, 30
local MIN = 10 -- copper a deal must make per item to be listed
local SHOWN = 40 -- rows a section draws
local MIN_SCANS = 4 -- scans of an item before its normal price is trusted
local SELL_DAYS = 3 -- buy no more than sells in this many days
local C_WHITE, C_GREY, C_GREEN = "|cffffffff", S.GREY, S.GOOD
local function money(c) return C_CurrencyInfo.GetCoinTextureString(math.max(0, math.floor(c))) end
local KINDS = {
	{ key = "houses", title = "Between houses" },
	{ key = "spike", title = "Spiked, not deals" },
	{ key = "bags", title = "In your bags" },
}
local page, list, content, detail, rows
local sections, byKey, chosen = {}, {}, nil
local thin = 0 -- items judged that had too little history
local home, neutral -- the scans read
local function clearSections() for _, k in ipairs(KINDS) do sections[k.key] = {} end end
clearSections()

local function font(parent, object, colour)
	local fs = parent:CreateFontString(nil, "OVERLAY", object)
	fs:SetJustifyH("LEFT")
	fs:SetJustifyV("TOP")
	if colour then fs:SetTextColor(unpack(colour)) end
	return fs
end
local function percent(house) return math.floor(WC.Market.Cut(house) * 100 + 0.5) end

-- The work, spread over frames so scans of 200,000 listings never stall the
-- game: one worker (an OnUpdate, BUDGET ms of a frame at most, resting in a
-- fight) judges each item listed at both houses once. The list is sorted and
-- drawn at most once a second, only while the tab is shown. It starts as the
-- world loads, so the deals are ready when the tab opens; scans done are kept:
-- reopening the tab on the same scans costs nothing.
local BUDGET = 2 -- ms a frame
local todo, dirty, unsorted = {}, false, false
local worker = CreateFrame("Frame")
worker:Hide()

-- a scan's listings of an item ("count,buyout,band,owner;...", the buyout
-- the whole stack's) as the stock at each price, the lowest price and all
-- the stock
local function listings(scan, id)
	local raw = scan and scan.items[id]
	if not raw then return nil end
	local at, low, all = {}, nil, 0
	for count, buyout in raw:gmatch("(%d+),(%d+),") do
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
	dirty, unsorted = true, true
end

-- The price an item can be counted on to sell at in a house, and its evidence.
local function proven(house, id, low)
	local ev = WC.Market.Evidence(house, id)
	if not ev or ev.scans < MIN_SCANS then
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

local function judge(id)
	local here, hereLow = listings(home, id)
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

local function step()
	if InCombatLockdown() then return end
	local stop = debugprofilestop() + BUDGET
	while #todo > 0 and debugprofilestop() < stop do
		local id = todo[#todo]
		todo[#todo] = nil
		judge(id)
	end
	if #todo == 0 then dirty = true end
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

local draw, drawDetail, lastDraw = nil, nil, 0
worker:SetScript("OnUpdate", function(self)
	local working = #todo > 0
	if working then step() progress() end
	if dirty and GetTime() - lastDraw >= 1 then draw() end
	if #todo == 0 and not dirty then self:Hide() end
end)

-- a name asked for has come: the rows show it at the next draw
local function loaded(id)
	if not asked[id] then return end
	asked[id] = nil
	dirty = true
	worker:Show()
end

-- what the bags hold with history, worth most first
local function readBags()
	for _, e in ipairs(sections.bags) do byKey[e.key] = nil end
	sections.bags = {}
	local held = {}
	for bag = 0, 4 do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info then held[info.itemID] = (held[info.itemID] or 0) + info.stackCount end
		end
	end
	for id, count in pairs(held) do
		local ev = WC.Market.Evidence(WC.Market.Home(), id)
		local other = WC.Market.Evidence(WC.Market.Neutral(), id)
		if ev or other then
			add({ kind = "bags", key = "bags:" .. id, id = id, count = count, ev = ev, other = other,
				gain = count * (ev or other).normal })
		end
	end
end

-- the newest scans, started over only when one is new
local why
local function check()
	why = nil
	if not WC.Market then
		why = "Prices need WoW Companion: Market, which saves the scans."
		draw()
		return
	end
	local h, n = WC.Market.Latest(WC.Market.Home()), WC.Market.Latest(WC.Market.Neutral())
	if not (h or n) then
		why = "No scan saved yet. At the auction house, run Auctionator's Full Scan with Replicate Scan on."
	end
	if h == home and n == neutral then
		readBags()
		draw()
		return
	end
	home, neutral = h, n
	clearSections()
	byKey, todo, thin = {}, {}, 0
	readBags()
	if h and n then
		for id in pairs(h.items) do
			if n.items[id] then todo[#todo + 1] = id end
		end
	end
	total = #todo
	if bar then bar.fill:SetMinMaxValues(0, math.max(1, total)) end
	worker:Show()
	draw()
end

-- The press on Buy: the chosen deal's next tier, at the house it is listed
-- at, one press a tier. A commodity (the house's own word, its item key) is
-- bought cheapest first, so asking for a tier's count buys that tier: the
-- press asks the house's price (StartCommoditiesPurchase, the press's own),
-- and when the price comes it is bought only if each is still within the
-- deal's limit, as the tab showed; dearer, nothing is bought and it says why.
-- Then the next tier is shown for the next press. Anything else needs its
-- listing found by a search, which our code never sends (AuctionSearch.lua).
local buying -- { e, tier } while the house is pricing or buying a tier
local function tierDone(e, said)
	buying = nil
	if said then WC.Say(said) end
	e.tier = e.tier + 1
	draw()
end
local events = CreateFrame("Frame")
for _, ev in ipairs({ "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE", "COMMODITY_PURCHASE_SUCCEEDED",
	"COMMODITY_PURCHASE_FAILED", "AUCTION_HOUSE_CLOSED" }) do
	events:RegisterEvent(ev)
end
events:SetScript("OnEvent", function(_, ev, _, paid)
	if not buying then return end
	local e, t = buying.e, buying.tier
	local name = e.link or e.name or ("item " .. e.id)
	if ev == "AUCTION_HOUSE_CLOSED" then
		buying = nil
		draw()
	elseif ev == "COMMODITY_PRICE_UPDATED" and not buying.asked then
		buying.asked = true
		if paid / t.n <= e.limit then
			C_AuctionHouse.ConfirmCommoditiesPurchase(e.id, t.n)
			buying.total = paid
		else
			C_AuctionHouse.CancelCommoditiesPurchase()
			tierDone(e, ("%s x%d now costs %s (%s each): no longer a deal, not bought."):format(
				name, t.n, money(paid), money(paid / t.n)))
		end
	elseif ev == "COMMODITY_PRICE_UNAVAILABLE" then
		tierDone(e, ("%s x%d: not that many listed any more, not bought."):format(name, t.n))
	elseif ev == "COMMODITY_PURCHASE_SUCCEEDED" then
		tierDone(e, ("Bought %s x%d for %s; it comes by mail."):format(name, t.n, money(buying.total or 0)))
	elseif ev == "COMMODITY_PURCHASE_FAILED" then
		tierDone(e, ("Buying %s x%d failed; skipped."):format(name, t.n))
	end
end)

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
	buying = { e = e, tier = t }
	C_AuctionHouse.StartCommoditiesPurchase(e.id, t.n)
	draw()
end

-- only the lit row and the details change
local function choose(key)
	if chosen == key then return end
	chosen = key
	for _, b in ipairs(rows.rows) do b:SetChosen(b.entry ~= nil and b.entry.key == key) end
	drawDetail()
end
local function rowOf(i)
	local b = rows:Row(i)
	if b.wired then return b end
	b.wired = true
	b:SetScript("OnEnter", function(self) if self.entry then choose(self.entry.key) end end)
	b:SetScript("OnClick", function(self) if self.entry then choose(self.entry.key) end end)
	WC.MarkFocusable(b)
	return b
end

local heads = {} -- per kind { title, note }: its heading in the list, the note when it is empty
local HEAD_H, NOTE_GAP = 24, 6
local FACTS = 5
local function build(p)
	local parts = S.ListPage(p, LIST, HEAD, function() draw() end)
	list, content, detail = parts.list, parts.content, parts.detail
	rows = S.List(content)
	for _, k in ipairs(KINDS) do
		local h = { title = font(content, "GameFontNormal", S.LABEL), note = font(content, "GameFontHighlightSmall", S.DIM) }
		h.title:SetWordWrap(false)
		heads[k.key] = h
	end

	detail.title = font(detail, "GameFontNormalLarge", S.NAME_LIT)
	detail.title:SetPoint("TOPLEFT", 0, -4)
	detail.title:SetPoint("RIGHT", -4, 0)
	detail.title:SetMaxLines(2)
	detail.state = font(detail, "GameFontHighlight")
	detail.state:SetPoint("TOPLEFT", detail.title, "BOTTOMLEFT", 0, -6)
	detail.state:SetPoint("RIGHT", -4, 0)
	detail.facts = {}
	for i = 1, FACTS do
		local label = font(detail, "GameFontNormal", S.LABEL)
		label:SetWidth(96)
		label:SetJustifyH("RIGHT")
		local value = font(detail, "GameFontHighlight")
		label:SetPoint("BOTTOMLEFT", detail, "BOTTOMLEFT", 0, 38 + (FACTS - i) * 20)
		value:SetPoint("TOPLEFT", label, "TOPRIGHT", 10, 0)
		value:SetPoint("RIGHT", detail, "RIGHT", -4, 0)
		value:SetWordWrap(false)
		detail.facts[i] = { label = label, value = value }
	end
	detail.empty = font(detail, "GameFontHighlight", S.DIM)
	detail.empty:SetPoint("CENTER", 0, 20)
	detail.empty:SetWidth(300)
	detail.empty:SetJustifyH("CENTER")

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
	bar.text = font(rim, "GameFontHighlightSmall")
	bar.text:SetPoint("CENTER")
	bar.text:SetJustifyH("CENTER")
	progress()

	-- Buy: a secure macro button (built out of combat; stowed in a fight with
	-- the window's other secure buttons, Stow.lua), cross bound to it while
	-- the cursor is on it
	WC.AfterCombat(function()
		local b = S.Button(detail, "WCPriceBuyButton", "SecureActionButtonTemplate")
		b:SetLabel("Buy")
		b:SetAttribute("type", "macro")
		b:SetAttribute("macrotext", "/run WCPriceBuy()")
		b:RegisterForClicks("AnyDown")
		WC.CrossPress(b)
		b:SetPoint("BOTTOMLEFT", -2, 0)
		WC.MarkFocusable(b)
		detail.buy = b
		draw()
	end)
end

local function history(ev)
	local rate = ev.perDay >= 1 and ("about %d a day"):format(ev.perDay + 0.5) or "under 1 a day"
	return money(ev.normal) .. C_GREY .. "  normal; sells near " .. "|r" .. (ev.sold and money(ev.sold) or "unknown")
		.. C_GREY .. (", %s, %d scans|r"):format(rate, ev.scans)
end
local function fact(i, label, value)
	local f = detail.facts[i]
	f.label:SetText(label)
	f.value:SetText(value)
	f.label:Show()
	f.value:Show()
end
local function ago(taken)
	local mins = math.floor((time() - taken) / 60)
	return mins < 60 and (mins .. " min ago") or mins < 1440 and (math.floor(mins / 60) .. " h ago")
		or (math.floor(mins / 1440) .. " days ago")
end
local function nextTier(e)
	local t = e.tiers[e.tier]
	if t and buying and buying.e == e then
		return C_WHITE .. ("Buying %d at %s each..."):format(t.n, money(t.each)) .. "|r"
	elseif t then
		return C_WHITE .. ("%d at %s each"):format(t.n, money(t.each)) .. "|r"
			.. C_GREY .. ("  price %d of %d|r"):format(e.tier, #e.tiers)
	end
	return C_GREY .. "every price tried|r"
end

-- what a section says when it is empty
local function emptyNote(kind, left)
	if why then return kind == "houses" and why or "" end
	if kind == "spike" then return "None on the newest scans." end
	if kind == "bags" then return "Nothing in your bags has price history." end
	if not neutral then return "Needs a replicate scan at a neutral house (Booty Bay, Gadgetzan, Everlook)." end
	if not home then return "Needs a scan of the " .. UnitFactionGroup("player") .. " house." end
	if left > 0 then return "Nothing yet; still checking." end
	if thin > 0 then
		return ("Nothing proven. %s items have under %d scans of history."):format(BreakUpLargeNumbers(thin), MIN_SCANS)
	end
	return "Nothing worth moving on the newest scans."
end

local function rowLines(e)
	named(e)
	local name = e.name or ("item " .. e.id)
	if e.kind == "houses" then
		return name, C_GREEN .. "+" .. money(e.gain) .. "|r" .. C_GREY .. (" for %d, %s to %s|r"):format(e.n, e.house, e.to)
	end
	if e.kind == "bags" then
		return name, C_GREY .. ("x%d, normal "):format(e.count) .. money((e.ev or e.other).normal) .. "|r"
	end
	return name, C_GREY .. "now " .. money(e.now) .. ", normal " .. money(e.ev.normal) .. "|r"
end

draw = function()
	lastDraw, dirty = GetTime(), false
	if not (page and page:IsVisible()) then return end
	if not list then build(page) end
	local left = #todo
	local count = 0
	for _, k in ipairs(KINDS) do
		local sec = sections[k.key]
		count = count + #sec
		if unsorted then
			table.sort(sec, function(a, b)
				if a.gain ~= b.gain then return a.gain > b.gain end
				return a.key < b.key
			end)
		end
	end
	unsorted = false
	local head = ("Prices  %s%d|r"):format(C_GREY, count)
	if left > 0 then head = head .. ("  %s%d to check|r"):format(C_GREY, left) end
	list.header:SetText(head)

	-- the rows, section by section, each section's heading in the room above
	-- its first row (an empty section's heading and note add to the next's)
	local found = chosen and byKey[chosen]
	if not found then
		for _, k in ipairs(KINDS) do found = found or sections[k.key][1] end
	end
	chosen = found and found.key
	local i, room, pending, prevRow = 0, {}, 0, nil
	local w = math.max(1, content:GetWidth() - 22)
	for _, k in ipairs(KINDS) do
		local sec, h = sections[k.key], heads[k.key]
		local showing = math.min(#sec, SHOWN)
		h.title:SetText(k.title .. C_GREY .. "  " .. (#sec > SHOWN
			and ("best %d of %s"):format(SHOWN, BreakUpLargeNumbers(#sec)) or #sec) .. "|r")
		h.title:ClearAllPoints()
		if prevRow then h.title:SetPoint("TOPLEFT", prevRow, "BOTTOMLEFT", 14, -NOTE_GAP - pending)
		else h.title:SetPoint("TOPLEFT", content, "TOPLEFT", 14, -NOTE_GAP - pending) end
		pending = pending + HEAD_H
		h.note:SetShown(#sec == 0)
		if #sec == 0 then
			h.note:SetWidth(w)
			h.note:SetText(emptyNote(k.key, left))
			h.note:ClearAllPoints()
			h.note:SetPoint("TOPLEFT", h.title, "BOTTOMLEFT", 0, -4)
			pending = pending + h.note:GetStringHeight() + 10
		end
		for j = 1, showing do
			local e = sec[j]
			i = i + 1
			local b = rowOf(i)
			b.entry = e
			b:SetLines(rowLines(e))
			b:SetChosen(e == found)
			room[i] = pending
			pending = 0
			prevRow = b
		end
	end
	content:SetHeight(math.max(1, -rows:Lay(i, 0, 2, room) + pending))
	drawDetail()
end

drawDetail = function()
	local left = #todo
	for _, f in ipairs(detail.facts) do f.label:Hide() f.value:Hide() end
	local e = chosen and byKey[chosen]
	detail.title:SetShown(e ~= nil)
	detail.state:SetShown(e ~= nil)
	detail.empty:SetShown(e == nil)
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
		detail.state:SetText(C_GREY .. ("Buy at %s, sell at %s; scanned %s|r"):format(e.house, e.to, ago(e.taken)))
		fact(1, "Next", nextTier(e))
		fact(2, "Buying", C_WHITE .. e.n .. "|r" .. C_GREY .. "  for " .. money(e.cost) .. ", from " .. money(e.tiers[1].each) .. " each|r")
		fact(3, "Sells for", money(e.sells) .. C_GREY .. ("  each; nets %s after %d%%|r"):format(money(e.net), percent(e.to)))
		fact(4, "History", history(e.ev))
		fact(5, "You make", C_GREEN .. money(e.gain) .. "|r" .. C_GREY .. ("  if these sell, about %d days' sales|r"):format(SELL_DAYS))
	elseif e.kind == "spike" then
		detail.state:SetText(C_GREY .. ("%s is far over normal: no deal from %s; scanned %s|r"):format(e.to, e.house, ago(e.taken)))
		fact(1, "Now", money(e.now) .. C_GREY .. "  the lowest at " .. e.to .. "|r")
		fact(2, "History", history(e.ev))
	else
		detail.state:SetText(C_GREY .. ("You have %d|r"):format(e.count))
		local n = 0
		for _, h in ipairs({ { WC.Market.Home(), e.ev }, { WC.Market.Neutral(), e.other } }) do
			if h[2] then
				n = n + 1
				fact(n, h[1], history(h[2]))
			end
		end
	end
	if detail.buy and e.tiers then
		local t = e.tiers[e.tier]
		detail.buy:SetLabel(t and ("Buy %d"):format(t.n) or "Buy")
	end
end

function M:Enable()
	self:Event("ITEM_DATA_LOAD_RESULT", function(_, id) loaded(id) end)
	self:On("MARKET_SCAN", function() check() end)
	self:Event("PLAYER_ENTERING_WORLD", function() check() end)
	self:Event("BAG_UPDATE_DELAYED", function()
		if page and page:IsVisible() then
			readBags()
			draw()
		end
	end)
end

WC.Companion.AddTab("Prices", function(p)
	page = p
	p:HookScript("OnShow", function() check() end)
end)
