-- The Counter's Buying door (the AH browse and buy design, player/research/ah-browse-buy-design-
-- 2026-12-04.md): find from what was read, buy from what is live. Its places on their own stack under
-- the Counter (circle pops one, the trail names them): the front (Find, the fund's offers, wanted:
-- the errands that are purchases, recent: the items whose Buy page was last opened, the house:
-- shelves, under usual, most sold; what was bought this visit in the panel), a List (a set of the
-- newest read's items, nearest match or most sold first, the preview beside: the item's reads as a
-- chart and its cheapest rungs), and the Buy page of one item.
--
-- A Buy page opens whole from what was read (its age said) and, at the house, asks the house once
-- for that item (WC.Trade.Look): its rows turn live. A commodity's rows are its ladder: up and down
-- put the choice through a rung, left and right trim one unit (AuctionBuy.lua's rules); cross is
-- Price n, then Buy n for the house's sum (a secure button: WCAHPrice, the game's two steps); the
-- sum, the dearest unit, the usual band, the gold and what is left after are the panel. An item's
-- rows are its listings, its versions (their bonuses) left and right; cross takes one, cross again
-- buys it at its buyout (WCAHBuyListing); for gear the panel sets the listing's stats against what
-- is worn there. No press without the house open, a live read and the gold; away from the house the
-- same pages read only, and triangle puts the item on a shopping list (an errand that ticks itself
-- when bought). The fund's offers open the same page, the plan's quantity chosen and its limit a line
-- the cursor stops at. Every number says its age.
if not (WC.Companion and WC.Companion.AddTab and WC.AuctionBuy) then return end

local S, B = WC.Style, WC.AuctionBuy
local money = WC.AuctionMoney
local X = { nav = {} }
WC.AuctionBuyTab = X
local PRICE, LISTING = "WCAuctionPriceButton", "WCAuctionListingButton"
local priceButton = CreateFrame("Button", PRICE, UIParent, "SecureActionButtonTemplate")
priceButton:SetAttribute("type", "macro")
priceButton:SetAttribute("macrotext", "/run WCAHPrice(WCAuctionBuyArgs())")
priceButton:RegisterForClicks("AnyDown")
local listingButton = CreateFrame("Button", LISTING, UIParent, "SecureActionButtonTemplate")
listingButton:SetAttribute("type", "macro")
listingButton:SetAttribute("macrotext", "/run WCAHBuyListing(WCAuctionListingArgs())")
listingButton:RegisterForClicks("AnyDown")
local RECENT, RECENT_SHOWN, LIST_ROWS, BUDGET = 30, 5, 200, 3

local function P() return WC.AuctionTabParts end
-- the rungs and the listing being bought, in the controls' bronze lit
local LIT = ("|cff%02x%02x%02x"):format(S.BRONZE_LIT[1] * 255, S.BRONZE_LIT[2] * 255, S.BRONZE_LIT[3] * 255)
local function top() return X.nav[#X.nav] end
local function ago(t) return P().ago(t) end
local function name(id) return C_Item.GetItemNameByID(id) or ("item " .. id) end
local function house() local Mk = WC.Market return Mk.Open() or Mk.Home() end
local function db()
	WowCompanionBagsDB = WowCompanionBagsDB or {}
	WowCompanionBagsDB.recentBuy = WowCompanionBagsDB.recentBuy or {}
	return WowCompanionBagsDB
end

-- The catalogue of the newest read: an entry an item ({ id, name, words, cheapest, units, versions,
-- class, sub }), made a slice a frame after the read changes, names filled as the game sends them
X.cat = { items = {}, order = {} }
local building = CreateFrame("Frame")
building:Hide()
local function startCatalogue()
	local latest = WC.Market.Latest(house())
	local c = X.cat
	if not latest or (c.taken == latest.taken and c.house == house()) then return end
	X.cat = { items = {}, order = {}, taken = latest.taken, house = house(), raw = latest.items, todo = {}, at = 1 }
	for id in pairs(latest.items) do X.cat.todo[#X.cat.todo + 1] = id end
	building:Show()
end
building:SetScript("OnUpdate", function(self)
	local c, t0 = X.cat, debugprofilestop()
	while c.todo and c.at <= #c.todo do
		local id = c.todo[c.at]
		c.at = c.at + 1
		local rungs = B.FromScan(c.raw[id])
		local units = 0
		for _, r in ipairs(rungs) do units = units + r.count end
		if units > 0 then
			local _, _, _, _, _, class, sub = C_Item.GetItemInfoInstant(id)
			local e = { id = id, cheapest = rungs[1].each, units = units, versions = #B.Versions(c.raw[id]), class = class, sub = sub }
			local n = C_Item.GetItemNameByID(id)
			if n then e.name, e.words = n, B.Words(n) else C_Item.RequestLoadItemDataByID(id) end
			c.items[id] = e
			c.order[#c.order + 1] = id
		end
		if debugprofilestop() - t0 > BUDGET then return end
	end
	c.todo = nil
	self:Hide()
	if X.shown() then P().draw() end
end)
function X.named(id)
	local e = X.cat.items[id]
	if e and not e.name then
		local n = C_Item.GetItemNameByID(id)
		if n then e.name, e.words = n, B.Words(n) end
	end
end
function X.ready() return X.cat.todo == nil and X.cat.taken ~= nil end
function X.shown() return P() and P().at() == "buying" end

-- What the market knows of an item, asked once a draw: the usual band and units a day
local evid = {}
local function evidence(id)
	local h = house()
	local key = h .. ":" .. id
	if evid[key] == nil then evid[key] = WC.Market.Evidence(h, id) or false end
	return evid[key] or nil
end

-- the sets a List shows
local function members(place)
	local out, c = {}, X.cat
	if place.set == "recent" then
		for _, id in ipairs(db().recentBuy) do out[#out + 1] = c.items[id] or { id = id, units = 0 } end
		return out
	end
	for _, id in ipairs(c.order) do
		local e = c.items[id]
		X.named(id)
		if place.set == "find" then
			e.match = B.Match(e.name, place.query)
			if e.match then out[#out + 1] = e end
		elseif place.set == "shelf" then
			if e.class == place.class and (place.sub == nil or e.sub == place.sub) then out[#out + 1] = e end
		elseif place.set == "under" or place.set == "sold" then
			local ev = evidence(id)
			e.perDay = ev and ev.perDay
			e.usual = ev and ev.normal
			if place.set == "under" and e.usual and e.cheapest < e.usual then out[#out + 1] = e end
			if place.set == "sold" and e.perDay and e.perDay > 0 then out[#out + 1] = e end
		end
	end
	if place.set == "sold" then
		table.sort(out, function(a, b) return (a.perDay or 0) > (b.perDay or 0) or ((a.perDay or 0) == (b.perDay or 0) and a.id < b.id) end)
	elseif place.set == "under" then
		table.sort(out, function(a, b) return a.cheapest / a.usual < b.cheapest / b.usual or (a.cheapest / a.usual == b.cheapest / b.usual and a.id < b.id) end)
	else
		for _, e in ipairs(out) do e.perDay = e.perDay or (evid[house() .. ":" .. e.id] and evid[house() .. ":" .. e.id].perDay) end
		table.sort(out, B.Before)
	end
	return out
end

-- the errands that are purchases still open: { id, count, plan }
local function wanted()
	local out = {}
	local E = WC.Errands
	if not (E and E.List) then return out end
	for _, e in ipairs(E.List()) do
		local b = e.done and e.done.bought
		if b and b.item then out[#out + 1] = { id = b.item, count = b.count or 1, plan = e.plan, errand = e.id } end
	end
	return out
end
X.wanted = wanted

-- what was bought at the house this visit: the trade record's purchases since it opened
local function boughtThisVisit()
	local out = {}
	local first, last = UnitName("player")
	local me = last and last ~= "" and (first .. " " .. last) or first
	local list = WowCompanionMarketDB and WowCompanionMarketDB.trades and WowCompanionMarketDB.trades[me] or {}
	for _, t in ipairs(list) do
		if t.ev == "bought" and (t.at or 0) >= (X.visit or math.huge) then out[#out + 1] = t end
	end
	return out
end

-- The stack ---------------------------------------------------------------

function X.push(place)
	X.nav[#X.nav + 1] = place
	P().choose(nil)
	P().draw()
end
-- circle: one place back; false when the stack is empty (the Counter's then)
function X.pop()
	local p = top()
	-- a price held or asked for is let go at the house, the page kept (the design: back to choosing)
	local buy = WC.Trade.Pending and WC.Trade.Pending()
	if p and p.kind == "buy" and buy and buy.id == p.id and buy.state ~= "sent" then
		WC.Trade.CancelPurchase("not now")
		P().draw()
		return true
	end
	if p and p.kind == "buy" and p.taken then
		p.taken = nil
		P().draw()
		return true
	end
	table.remove(X.nav)
	if p and p.came then
		local came = p.came
		X.nav = {}
		came.back()
		return true
	end
	P().choose(p and p.key or nil)
	return #X.nav > 0
end
function X.open()
	X.nav = { { kind = "front", key = "front" } }
	startCatalogue()
end
local function trail()
	local out = { "Counter" }
	for _, p in ipairs(X.nav) do out[#out + 1] = p.title or "Buying" end
	return table.concat(out, "  >  ")
end

-- a Buy page for item id (opened from a row, an offer, a wanted errand, the Compendium)
function X.buy(id, opts)
	opts = opts or {}
	local list = db().recentBuy
	for i = #list, 1, -1 do if list[i] == id then table.remove(list, i) end end
	table.insert(list, 1, id)
	while #list > RECENT do table.remove(list) end
	local p = { kind = "buy", key = "buy:" .. id, id = id, title = name(id), want = opts.want, plan = opts.plan, came = opts.came }
	X.nav[#X.nav + 1] = p
	X.read(p)
	P().choose(nil)
	P().draw()
end
-- the live read of a Buy page's item, at the house: the rows turn live when it answers
function X.read(p)
	if not WC.Market.Open() then return end
	p.asking = true
	WC.Trade.Look(p.id, function(_, l)
		p.asking = nil
		if l and l.rows then p.live = l end
		if X.shown() then P().draw() end
	end)
end

-- A Buy page's rungs and whether it is live: { rungs, live, at, commodity }
local function ladderOf(p)
	if p.live then
		return { rungs = B.FromLook(p.live.rows), live = true, at = p.live.at, commodity = p.live.commodity, rows = p.live.rows }
	end
	local latest = WC.Market.Latest(house())
	local raw = latest and latest.items[p.id]
	local commodity
	local info = C_AuctionHouse and C_AuctionHouse.GetItemKeyInfo and C_AuctionHouse.GetItemKeyInfo(C_AuctionHouse.MakeItemKey(p.id))
	if info then commodity = info.isCommodity end
	if commodity == nil then
		local _, _, _, _, _, class = C_Item.GetItemInfoInstant(p.id)
		commodity = not (class == 2 or class == 4)
	end
	return { rungs = B.FromScan(raw), live = false, at = latest and latest.taken, commodity = commodity, raw = raw }
end
X.ladderOf = ladderOf

-- the gold this page spends: the fund's (an offer's) or the player's
local function gold(p)
	return GetMoney()
end

-- Drawing ---------------------------------------------------------------

-- A place's rows from specs { { e, title, line, right, icon, label } } in their order: the choice
-- by its key, else the row now at its position (one cursor, Style.List:Pick), the page told which
-- (its entry and row: what cross and the panel read). Returns the chosen entry and its row.
local function lay(specs, chosenKey)
	local P_ = P()
	local keys = {}
	for i, sp in ipairs(specs) do keys[i] = sp.e.key end
	local at = P_.pick(keys, chosenKey)
	local found, foundRow
	for i, sp in ipairs(specs) do
		if sp.label then P_.rows:Label(i, sp.label) end
		local b = P_.rows:Row(i)
		b.entry = sp.e
		b:SetIcon(sp.icon)
		b:SetLines(sp.title, sp.line)
		b:SetRight(sp.right)
		b:SetChosen(i == at)
		if i == at then found, foundRow = sp.e, b end
	end
	P_.content:SetHeight(math.max(1, -P_.rows:Lay(#specs, 0, 2)))
	P_.setChosen(found, foundRow)
	return found, foundRow
end

function X.drawFront()
	local P_ = P()
	P_.list.header:SetText(trail())
	local specs, pending = {}, nil
	local function add(e, title, line, right, icon)
		specs[#specs + 1] = { e = e, title = title, line = line, right = right, icon = icon, label = pending }
		pending = nil
	end
	local function label(text) pending = text end
	add({ key = "find", find = true }, "Find on the house", S.GREY .. (X.ready() and ("%d items read %s"):format(#X.cat.order, ago(X.cat.taken)) or "reading the read") .. "|r")
	local offers = P_.offers()
	if #offers > 0 then
		label("Offered by the fund")
		for _, o in ipairs(offers) do
			add({ key = "offer:" .. o.key, offer = o, id = o.id }, o.name, S.GREY .. ("x%d up to %s each"):format(o.room, money(o.limit)) .. "|r")
		end
	end
	local w = wanted()
	if #w > 0 then
		label("Wanted")
		for _, x in ipairs(w) do
			add({ key = "want:" .. x.errand, want = x, id = x.id }, name(x.id), S.GREY .. ("x%d%s"):format(x.count, x.plan and (" for " .. x.plan) or "") .. "|r")
		end
	end
	local recent = db().recentBuy
	if #recent > 0 then
		label("Recent")
		for k = 1, math.min(RECENT_SHOWN, #recent) do
			local id = recent[k]
			local e = X.cat.items[id]
			add({ key = "recent:" .. id, id = id }, name(id), S.GREY .. (e and ("%d up, from %s"):format(e.units, money(e.cheapest)) or "not up at the read") .. "|r")
		end
		if #recent > RECENT_SHOWN then add({ key = "list:recent", list = { set = "recent", title = "Recent" } }, ("All %d recent"):format(#recent), nil) end
	end
	label("The house")
	add({ key = "shelves", shelves = true }, "Shelves", S.GREY .. (X.ready() and ("%d items"):format(#X.cat.order) or "reading the read") .. "|r")
	add({ key = "list:under", list = { set = "under", title = "Under usual" } }, "Under usual", S.GREY .. "cheapest under its usual low" .. "|r")
	add({ key = "list:sold", list = { set = "sold", title = "Most sold" } }, "Most sold", S.GREY .. "by units leaving a day" .. "|r")
	lay(specs, P_.chosen())
	local d = P_.detail
	d.chart:Hide()
	d:ShowHead(true)
	d.title:SetText(WC.Market.Open() and "You are at the house" or "Away from the house")
	d.state:SetText(S.GREY .. ("You have %s"):format(money(GetMoney())) .. "|r")
	local lines = {}
	local got = boughtThisVisit()
	if #got > 0 then
		lines[#lines + 1] = "Bought this visit"
		for k = #got, math.max(1, #got - 5), -1 do
			local t = got[k]
			lines[#lines + 1] = S.GREY .. ("%s x%d  %s  in the mail"):format(name(t.id), t.units or 1, money(t.total or 0)) .. "|r"
		end
	elseif not WC.Market.Open() then
		lines[1] = "Pages read only from the newest read away from the house."
	end
	P_.say(lines)
end

function X.drawShelves()
	local P_ = P()
	P_.list.header:SetText(trail())
	local chosenKey = P_.chosen()
	local count = {}
	for _, id in ipairs(X.cat.order) do
		local e = X.cat.items[id]
		if e.class then count[e.class] = (count[e.class] or 0) + 1 end
	end
	local classes = {}
	for class in pairs(count) do classes[#classes + 1] = class end
	table.sort(classes, B.ShelfOrder)
	local specs = {}
	for _, class in ipairs(classes) do
		specs[#specs + 1] = { e = { key = "shelf:" .. class, shelf = class }, title = C_Item.GetItemClassInfo(class) or ("Class " .. class),
			right = tostring(count[class]) }
	end
	local found = lay(specs, chosenKey)
	local d = P_.detail
	d.chart:Hide()
	d:ShowHead(found ~= nil)
	if not found then
		d.empty:SetText(X.ready() and "Nothing in the newest read." or "Reading the read.")
		return P_.say({})
	end
	-- the shelf under the cursor: its kinds and their counts
	local subs, n = {}, {}
	for _, id in ipairs(X.cat.order) do
		local e = X.cat.items[id]
		if e.class == found.shelf and e.sub then
			if not n[e.sub] then subs[#subs + 1] = e.sub end
			n[e.sub] = (n[e.sub] or 0) + 1
		end
	end
	table.sort(subs)
	d.title:SetText(C_Item.GetItemClassInfo(found.shelf) or "")
	d.state:SetText(S.GREY .. ("read %s"):format(ago(X.cat.taken)) .. "|r")
	local lines = {}
	for k = 1, math.min(9, #subs) do
		lines[#lines + 1] = ("%s  %d"):format(C_Item.GetItemSubClassInfo(found.shelf, subs[k]) or ("Kind " .. subs[k]), n[subs[k]])
	end
	P_.say(lines)
end

-- a shelf's kinds as rows (one shelf, its kinds; a shelf of one kind opens its List straight)
function X.drawShelf(place)
	local P_ = P()
	P_.list.header:SetText(trail())
	local chosenKey = P_.chosen()
	local subs, n = {}, {}
	for _, id in ipairs(X.cat.order) do
		local e = X.cat.items[id]
		if e.class == place.class and e.sub then
			if not n[e.sub] then subs[#subs + 1] = e.sub end
			n[e.sub] = (n[e.sub] or 0) + 1
		end
	end
	table.sort(subs)
	local specs = {}
	for _, sub in ipairs(subs) do
		local title = C_Item.GetItemSubClassInfo(place.class, sub) or ("Kind " .. sub)
		specs[#specs + 1] = { e = { key = "sub:" .. sub, list = { set = "shelf", class = place.class, sub = sub, title = title } },
			title = title, right = tostring(n[sub]) }
	end
	lay(specs, chosenKey)
	P_.detail.chart:Hide()
	P_.detail:ShowHead(false)
	P_.say({})
end

-- the preview of an item in a List: its reads as a chart and its cheapest rungs
local function preview(id)
	local P_ = P()
	local d = P_.detail
	local f = P_.facts(id)
	d:ShowHead(true)
	d.title:SetText(name(id))
	d.state:SetText(S.GREY .. (f.read and ("read %s"):format(ago(f.read)) or "never read") .. "|r")
	d.chart:Show()
	d.chart:Plot(f.reads, f.ladder[1] and f.ladder[1].each or nil, nil)
	d.chart:Range(14 * 86400)
	local lines, more = {}, 0
	for k, r in ipairs(f.ladder) do
		if k <= 3 then lines[#lines + 1] = ("%s   x%d"):format(money(r.each), r.count) else more = more + r.count end
	end
	if more > 0 then lines[#lines] = lines[#lines] .. ("   %d more"):format(more) end
	if #lines == 0 then lines[1] = "Not up at the newest read" end
	if f.usualLo then lines[#lines + 1] = ("Usual %s to %s"):format(money(f.usualLo), money(f.usualHi)) end
	if f.perDay then lines[#lines + 1] = ("Leaves about %d a day"):format(math.floor(f.perDay + 0.5)) end
	local bags = C_Item.GetItemCount(id, true)
	if bags and bags > 0 then lines[#lines + 1] = ("%d in your bags"):format(bags) end
	P_.say(lines)
end

function X.drawList(place)
	local P_ = P()
	P_.list.header:SetText(trail())
	local specs = {}
	if place.set == "find" then
		specs[1] = { e = { key = "type", type = true }, title = place.query ~= "" and ("Find: %s"):format(place.query) or "Type to find",
			line = S.GREY .. (X.ready() and "on the newest read" or "reading the read") .. "|r" }
	end
	local set = (place.set ~= "find" or (place.query or "") ~= "") and members(place) or {}
	for k = 1, math.min(LIST_ROWS, #set) do
		local e = set[k]
		local line = place.set == "under" and e.usual and ("usual about %s"):format(money(e.usual))
			or e.versions and e.versions > 1 and ("%d up, %d versions"):format(e.units, e.versions)
			or ("%d up"):format(e.units or 0)
		specs[#specs + 1] = { e = { key = "item:" .. e.id, id = e.id }, title = e.name or name(e.id), line = S.GREY .. line .. "|r",
			right = e.cheapest and ((e.versions or 1) > 1 and "from " or "") .. money(e.cheapest) or nil,
			label = k == 1 and ("On the house  %s"):format(ago(X.cat.taken)) or nil }
	end
	local found = lay(specs, P_.chosen())
	if place.set == "find" then X.typeRow = P_.rows.rows[1] end
	if found and found.id then return preview(found.id) end
	local d = P_.detail
	d.chart:Hide()
	d:ShowHead(false)
	d.empty:SetText(place.set == "find" and (place.query == "" and "Type a name: every word the start of one of the item's."
		or ("Nothing on the newest read matches %s."):format(place.query)) or (X.ready() and "None now." or "Reading the read."))
	P_.say({})
end

-- the panel of a commodity's Buy page: the sum of the choice, the gold, the house's quote
local function commodityPanel(p, L, n, total, dearest)
	local P_ = P()
	local f = P_.facts(p.id)
	local d = P_.detail
	d:ShowHead(true)
	d.title:SetText(name(p.id))
	d.state:SetText(S.GREY .. (L.live and "live" or L.at and ("read %s"):format(ago(L.at)) or "never read") .. (p.asking and ", asking the house" or "") .. "|r")
	d.chart:Show()
	d.chart:Plot(f.reads, dearest, nil)
	d.chart:Range(14 * 86400)
	local lines = {}
	local buy = WC.Trade.Pending and WC.Trade.Pending()
	local quoted = buy and buy.id == p.id and buy.n == n and buy.total and not buy.auctionID
	if n > 0 then
		lines[#lines + 1] = (WC.Market.Open() and "%d for  %s" or "%d would be  %s"):format(n, money(quoted and buy.total or total))
		lines[#lines + 1] = ("each  %s    dearest  %s"):format(money(math.floor((quoted and buy.total or total) / n)), money(dearest or 0))
	end
	if quoted then
		local held = C_AuctionHouse.GetQuoteDurationRemaining and C_AuctionHouse.GetQuoteDurationRemaining() or 0
		local rise = buy.total - total
		lines[#lines + 1] = rise > 0 and (S.BAD .. ("%s more than shown"):format(money(rise)) .. "|r") or (S.GOOD .. "The house's price, as shown" .. "|r")
		lines[#lines + 1] = ("price held %d s"):format(math.floor(held + 0.5))
	end
	if f.usualLo then lines[#lines + 1] = ("Usual  %s to %s"):format(money(f.usualLo), money(f.usualHi)) end
	local have = gold(p)
	lines[#lines + 1] = ("You have  %s"):format(money(have))
	local cost = quoted and buy.total or total
	if cost > have then lines[#lines + 1] = S.BAD .. ("Short by  %s"):format(money(cost - have)) .. "|r"
	elseif n > 0 then lines[#lines + 1] = ("After  %s"):format(money(have - cost)) end
	if p.plan then lines[#lines + 1] = S.GREY .. ("The fund's plan: up to %d at %s or under"):format(p.plan.room, money(p.plan.limit)) .. "|r" end
	local r = WC.Trade.Refusal and WC.Trade.Refusal()
	if r and r.id == p.id and not r.auctionID and time() - r.at < 60 then lines[#lines + 1] = S.BAD .. "The house refused: press Price again" .. "|r" end
	if L.live and p.scanCheapest and L.rungs[1] and L.rungs[1].each ~= p.scanCheapest then
		lines[#lines + 1] = S.GREY .. ("Was %s at the read"):format(money(p.scanCheapest)) .. "|r"
	end
	P_.say(lines)
end

-- a commodity's Buy page: its rungs as rows, the choice lit
function X.drawCommodity(p, L)
	local P_ = P()
	P_.list.header:SetText(trail())
	local last = p.plan and B.Upto(L.rungs, p.plan.limit) or #L.rungs
	if not p.scanCheapest and not L.live and L.rungs[1] then p.scanCheapest = L.rungs[1].each end
	if not p.sel or (p.sel.r > math.max(1, last)) then
		p.sel = p.want and B.ForUnits(L.rungs, p.want, last) or B.Through(L.rungs, 1, last)
		if p.sel and not p.want then p.sel.k = 1 end
	end
	local sel = p.sel
	local shown = math.min(#L.rungs, 40)
	if #L.rungs > 0 then P_.rows:Label(1, L.live and "On the house  live" or ("On the house  %s"):format(L.at and ago(L.at) or "never read")) end
	local foundRow
	for i = 1, shown do
		local r = L.rungs[i]
		local inChoice = sel and i <= sel.r
		local words = money(r.each)
		local line = S.GREY .. ("x%d"):format(r.count) .. (r.mine and "  yours" or "") .. "|r"
		if sel and i == sel.r then line = S.WHITE .. ("<  %d of %d  >"):format(sel.k, r.count) .. "|r" end
		if p.plan and i > last then line = S.GREY .. ("x%d  past the plan"):format(r.count) .. "|r" end
		local b = P_.rows:Row(i)
		b.entry = { key = "rung:" .. i, rung = i, past = p.plan and i > last or nil }
		b:SetIcon(nil)
		b:SetLines(inChoice and (LIT .. words .. "|r") or words, line)
		b:SetRight(nil)
		b:SetChosen(sel and i == sel.r)
		if sel and i == sel.r then foundRow = b end
	end
	local i = shown
	if #L.rungs > shown then
		i = i + 1
		local more = 0
		for k = shown + 1, #L.rungs do more = more + L.rungs[k].count end
		local b = P_.rows:Row(i)
		b.entry = { key = "more" }
		b:SetIcon(nil)
		b:SetLines(S.GREY .. ("%d more rungs, %d units"):format(#L.rungs - shown, more) .. "|r", nil)
		b:SetRight(nil)
		b:SetChosen(false)
	end
	P_.rows:Label(i + 1, "About")
	i = i + 1
	local about = P_.rows:Row(i)
	about.entry = { key = "about", about = true }
	about:SetIcon(nil)
	about:SetLines(name(p.id), S.GREY .. "its page in the Compendium" .. "|r")
	about:SetRight(nil)
	about:SetChosen(P_.chosen() == "about")
	if P_.chosen() == "about" then foundRow = about end
	P_.content:SetHeight(math.max(1, -P_.rows:Lay(i, 0, 2)))
	P_.setChosen(foundRow and foundRow.entry or nil, foundRow)
	if #L.rungs == 0 then
		local d = P_.detail
		d.chart:Hide()
		d:ShowHead(true)
		d.title:SetText(name(p.id))
		d.state:SetText(S.GREY .. (p.asking and "asking the house" or "None up") .. "|r")
		return P_.say({ L.live and "None up now." or "None up at the newest read." })
	end
	local n, total, dearest = B.Sum(L.rungs, sel)
	commodityPanel(p, L, n, total, dearest)
end

-- An item's listings: from the live read (each its auction), else the newest read's versions
local TIME_LEFT
local function leftWords(band)
	if not TIME_LEFT and Enum.AuctionHouseTimeLeftBand then
		TIME_LEFT = { [Enum.AuctionHouseTimeLeftBand.Short] = "30 m", [Enum.AuctionHouseTimeLeftBand.Medium] = "2 h",
			[Enum.AuctionHouseTimeLeftBand.Long] = "12 h", [Enum.AuctionHouseTimeLeftBand.VeryLong] = "48 h" }
	end
	return TIME_LEFT and TIME_LEFT[band] or ""
end
-- a listing's version: its bonuses ("" plain) and the words for it (the suffix in its link's name)
local function versionOf(link)
	local bonus = link and WC.Market.Bonuses(link) or ""
	local n = link and C_Item.GetItemInfo(link)
	return bonus or "", n
end

-- what the listing changes against what is worn in its slot: { "+4 Agility", ... }
local SLOT = { INVTYPE_HEAD = 1, INVTYPE_NECK = 2, INVTYPE_SHOULDER = 3, INVTYPE_BODY = 4, INVTYPE_CHEST = 5, INVTYPE_ROBE = 5,
	INVTYPE_WAIST = 6, INVTYPE_LEGS = 7, INVTYPE_FEET = 8, INVTYPE_WRIST = 9, INVTYPE_HAND = 10, INVTYPE_FINGER = 11,
	INVTYPE_TRINKET = 13, INVTYPE_CLOAK = 15, INVTYPE_WEAPON = 16, INVTYPE_2HWEAPON = 16, INVTYPE_WEAPONMAINHAND = 16,
	INVTYPE_SHIELD = 17, INVTYPE_WEAPONOFFHAND = 17, INVTYPE_HOLDABLE = 17, INVTYPE_RANGED = 18, INVTYPE_RANGEDRIGHT = 18,
	INVTYPE_THROWN = 18, INVTYPE_RELIC = 18 }
function X.against(link)
	local _, _, _, equip = C_Item.GetItemInfoInstant(link)
	local slot = SLOT[equip or ""]
	if not slot then return nil end
	local worn = GetInventoryItemLink("player", slot)
	local a = C_Item.GetItemStats(link) or {}
	local w = worn and C_Item.GetItemStats(worn) or {}
	local out, keys = {}, {}
	for k in pairs(a) do keys[k] = true end
	for k in pairs(w) do keys[k] = true end
	for k in pairs(keys) do
		local diff = (a[k] or 0) - (w[k] or 0)
		if diff ~= 0 then out[#out + 1] = ("%+d %s"):format(diff, _G[k] or k) end
	end
	table.sort(out)
	return out, worn
end

function X.drawItem(p, L)
	local P_ = P()
	P_.list.header:SetText(trail())
	local listings = {}
	if L.live then
		for _, r in ipairs(L.rows or {}) do
			local bonus, vname = versionOf(r.link)
			listings[#listings + 1] = { each = r.each, units = r.units, mine = r.mine, auctionID = r.auctionID, link = r.link, left = r.left,
				bonus = bonus, vname = vname }
		end
	else
		for _, v in ipairs(B.Versions(L.raw)) do
			listings[#listings + 1] = { each = v.cheapest, units = v.count, bonus = v.bonus, read = true }
		end
	end
	-- the versions, the chips: All first, then each by its cheapest
	local versions, seen = { { bonus = nil, name = "All" } }, {}
	for _, l in ipairs(listings) do
		if not seen[l.bonus] then
			seen[l.bonus] = true
			versions[#versions + 1] = { bonus = l.bonus, name = l.vname or (l.bonus == "" and "Plain" or ("Version " .. (#versions))) }
		end
	end
	p.versions = versions
	p.version = math.min(p.version or 1, #versions)
	local want = versions[p.version].bonus
	local i, foundRow = 0, nil
	local chips = {}
	for k, v in ipairs(versions) do chips[#chips + 1] = k == p.version and ("[" .. v.name .. "]") or v.name end
	if #versions > 2 then P_.list.header:SetText(trail() .. "    " .. table.concat(chips, " | ")) end
	P_.rows:Label(1, L.live and "Buyout  live" or ("Buyout  %s"):format(L.at and ago(L.at) or "never read"))
	for _, l in ipairs(listings) do
		if want == nil or l.bonus == want then
			i = i + 1
			local b = P_.rows:Row(i)
			local key = l.auctionID and ("auction:" .. l.auctionID) or ("version:" .. l.bonus)
			b.entry = { key = key, listing = l }
			b:SetIcon(nil)
			local taken = p.taken and p.taken.auctionID == l.auctionID
			local refused = WC.Trade.Refusal and WC.Trade.Refusal()
			local words = l.mine and "yours" or (l.read and ("%d up at the read"):format(l.units)) or leftWords(l.left)
			if refused and l.auctionID and refused.auctionID == l.auctionID then words = S.BAD .. B.Refused(refused.err, X.errNames()) .. "|r" end
			b:SetLines((taken and LIT or "") .. money(l.each) .. (taken and "|r" or ""), S.GREY .. (l.vname and #versions > 2 and want == nil and (l.vname .. "  ") or "") .. words .. "|r")
			b:SetRight(l.units > 1 and not l.read and ("x" .. l.units) or nil)
			local on = P_.chosen() == key or (not P_.chosen() and i == 1)
			b:SetChosen(on)
			if on then foundRow = b end
		end
	end
	P_.rows:Label(i + 1, "About")
	i = i + 1
	local about = P_.rows:Row(i)
	about.entry = { key = "about", about = true }
	about:SetIcon(nil)
	about:SetLines(name(p.id), S.GREY .. "its page in the Compendium" .. "|r")
	about:SetRight(nil)
	about:SetChosen(P_.chosen() == "about")
	if P_.chosen() == "about" then foundRow = about end
	P_.content:SetHeight(math.max(1, -P_.rows:Lay(i, 0, 2)))
	P_.setChosen(foundRow and foundRow.entry or nil, foundRow)
	-- the panel: for gear the listing against what is worn, else the chart; then the price facts
	local d = P_.detail
	local l = foundRow and foundRow.entry.listing
	d:ShowHead(true)
	d.title:SetText(l and l.link or name(p.id))
	d.state:SetText(S.GREY .. (L.live and "live" or L.at and ("read %s"):format(ago(L.at)) or "never read") .. (p.asking and ", asking the house" or "") .. "|r")
	local f = P_.facts(p.id)
	local lines = {}
	local diff, worn = l and l.link and X.against(l.link)
	if diff then
		d.chart:Hide()
		lines[#lines + 1] = worn and ("Against your %s:"):format(C_Item.GetItemInfo(worn) or "worn") or "Nothing worn there:"
		for k = 1, math.min(4, #diff) do lines[#lines + 1] = "  " .. diff[k] end
		if #diff == 0 then lines[#lines + 1] = "  the same stats" end
	else
		d.chart:Show()
		d.chart:Plot(f.reads, l and l.each or nil, nil)
		d.chart:Range(14 * 86400)
	end
	if l then lines[#lines + 1] = ("Buyout  %s"):format(money(l.each)) end
	if f.usualLo then lines[#lines + 1] = ("Usual  %s to %s"):format(money(f.usualLo), money(f.usualHi)) end
	lines[#lines + 1] = ("You have  %s"):format(money(GetMoney()))
	if l and l.each <= GetMoney() then lines[#lines + 1] = ("After  %s"):format(money(GetMoney() - l.each)) end
	if not L.live then lines[#lines + 1] = S.GREY .. (WC.Market.Open() and "Asking the house for its listings" or "Bought at the house: square guides there") .. "|r" end
	P_.say(lines)
end

-- the house's error numbers by name (Enum.AuctionHouseError), for B.Refused
local errNames
function X.errNames()
	if not errNames then
		errNames = {}
		for k, v in pairs(Enum.AuctionHouseError or {}) do errNames[v] = k end
	end
	return errNames
end

function X.drawBuy(p)
	local L = ladderOf(p)
	if L.commodity then return X.drawCommodity(p, L) end
	X.drawItem(p, L)
end

function X.Draw()
	startCatalogue()
	if #X.nav == 0 then X.open() end
	local p = top()
	for _, r in ipairs(P().rows.rows) do r.entry = nil end
	if p.kind == "front" then return X.drawFront() end
	if p.kind == "shelves" then return X.drawShelves() end
	if p.kind == "shelf" then return X.drawShelf(p) end
	if p.kind == "list" then return X.drawList(p) end
	X.drawBuy(p)
end

-- The pad ---------------------------------------------------------------

-- the cursor onto a row (not with the mouse: a click chooses)
function X.Enter(e)
	local p = top()
	if p and p.kind == "buy" and e.rung and not e.past then
		local L = ladderOf(p)
		if not (p.sel and p.sel.r == e.rung) then p.sel = B.Through(L.rungs, e.rung) end
	end
	P().choose(e.key)
	P().draw()
end
-- cross on a row (a click): in, or take a listing
function X.Press(e)
	local p = top()
	if e.find then return X.push({ kind = "list", set = "find", title = "Find", query = "", key = "find" }) end
	if e.type then return X.type() end
	if e.shelves then return X.push({ kind = "shelves", title = "Shelves", key = "shelves" }) end
	if e.shelf then return X.push({ kind = "shelf", class = e.shelf, title = C_Item.GetItemClassInfo(e.shelf) or "Shelf", key = e.key }) end
	if e.list then
		local l = {}
		for k, v in pairs(e.list) do l[k] = v end
		l.kind, l.key = "list", e.key
		return X.push(l)
	end
	if e.about and p and p.kind == "buy" then return X.about(p) end
	if e.offer then return X.buy(e.offer.id, { want = e.offer.room, plan = e.offer }) end
	if e.want then return X.buy(e.want.id, { want = e.want.count }) end
	if e.id and not e.listing then return X.buy(e.id) end
	if e.rung and p and p.kind == "buy" then
		if WC.Mouse() then
			local L = ladderOf(p)
			if not e.past then p.sel = B.Through(L.rungs, e.rung) end
			P().draw()
		end
		return
	end
	if e.listing and p and p.kind == "buy" then
		local l = e.listing
		if l.auctionID and not l.mine and WC.Market.Open() and p.live and l.each <= GetMoney() then
			p.taken = { auctionID = l.auctionID, each = l.each }
			P().draw()
		end
	end
end
-- left and right: trim the choice by a unit (a commodity), or the next version (an item)
function X.Step(dir)
	local p = top()
	if not (p and p.kind == "buy") then return end
	local L = ladderOf(p)
	if L.commodity then
		local buy = WC.Trade.Pending and WC.Trade.Pending()
		if buy and buy.id == p.id and buy.total then return end -- a price held: the choice is the quote's
		p.sel = B.Trim(L.rungs, p.sel, dir, p.plan and B.Upto(L.rungs, p.plan.limit) or nil)
	elseif p.versions then
		p.version = math.max(1, math.min(#p.versions, (p.version or 1) + dir))
		p.taken = nil
		P().choose(nil)
	end
	P().draw()
end
-- the secure button cross clicks here, nil when cross is the row's own press
function X.CrossButton()
	local p = top()
	if not (p and p.kind == "buy") or not WC.Market.Open() then return nil end
	local L = ladderOf(p)
	if L.commodity then
		local e = P().entry()
		if not (e and e.rung) or not L.live or p.asking then return nil end
		local n, total = B.Sum(L.rungs, p.sel)
		if n < 1 or total > GetMoney() then return nil end
		return PRICE
	end
	if p.taken and p.taken.each <= GetMoney() then return LISTING end
	return nil
end
function WCAuctionBuyArgs()
	local p = top()
	if not (p and p.kind == "buy" and p.sel) then return end
	local L = ladderOf(p)
	local n = B.Sum(L.rungs, p.sel)
	return p.id, n, p.plan and p.plan.limit or nil
end
function WCAuctionListingArgs()
	local p = top()
	if not (p and p.taken) then return end
	return p.taken.auctionID, p.taken.each, p.id
end

-- the legend
function X.Prompts()
	local out = {}
	local p = top()
	local back = #X.nav > 1 and (X.nav[#X.nav - 1].title or "Buying") or (p and p.came and p.came.trail[#p.came.trail]) or "Counter"
	if p and p.came then back = p.came.trail[#p.came.trail] end
	if not p then return out end
	local e = P().entry()
	if p.kind == "buy" then
		local L = ladderOf(p)
		if L.commodity then
			local buy = WC.Trade.Pending and WC.Trade.Pending()
			local n, total = B.Sum(L.rungs, p.sel)
			if X.CrossButton() then
				if buy and buy.id == p.id and buy.n == n and buy.total then
					out[#out + 1] = { "PAD1", ("Buy %d for %s"):format(n, money(buy.total)) }
				elseif buy and buy.id == p.id then
					out[#out + 1] = { "PAD1", "asking the house" }
				else
					out[#out + 1] = { "PAD1", ("Price %d"):format(n) }
				end
			elseif e and e.about then
				out[#out + 1] = { "PAD1", "Its page" }
			end
			out[#out + 1] = { "PAD2", buy and buy.id == p.id and buy.total and "Not now" or back }
			out[#out + 1] = { "PADDLEFT", "Fewer / more" }
		else
			if p.taken then
				out[#out + 1] = { "PAD1", ("Buy for %s"):format(money(p.taken.each)) }
				out[#out + 1] = { "PAD2", "Put back" }
			else
				if e and e.listing and e.listing.auctionID and not e.listing.mine and WC.Market.Open() and e.listing.each <= GetMoney() then out[#out + 1] = { "PAD1", "Take" } end
				if e and e.about then out[#out + 1] = { "PAD1", "Its page" } end
				out[#out + 1] = { "PAD2", back }
				if p.versions and #p.versions > 2 then out[#out + 1] = { "PADDLEFT", "Version" } end
			end
		end
		if not WC.Market.Open() then out[#out + 1] = { "PAD3", "Guide to the house" } end
		return out
	end
	if e and (e.find or e.shelves or e.shelf or e.list or e.id or e.offer or e.want) then
		out[#out + 1] = { "PAD1", (e.id and not e.list) and ("Buy %s"):format(name(e.id)) or "Open" }
	elseif e and e.type then
		out[#out + 1] = { "PAD1", "Type" }
	end
	out[#out + 1] = { "PAD2", back }
	return out
end

-- square: away from the house, the arrow to it
function X.Square()
	local where = WC.Market.Where and WC.Market.Where(house())
	if WC.Market.Open() or not where then return end
	if WC.Aim and WC.Aim.Set then WC.Aim.Set("auction", "house", { { map = where.map, x = where.x, y = where.y } }, "Auction house") end
end
function X.SquareLabel()
	if WC.Market.Open() then return nil end
	return (WC.Market.Where and WC.Market.Where(house())) and "Guide to the house" or nil
end

-- the Buy page's item in the Compendium, this page beneath it
function X.about(p)
	if not (WC.Companion.CanOpen and WC.Companion.CanOpen("thing")) then return end
	WC.Companion.Open("thing", "item:" .. p.id, { key = "auction:buy", tab = "Auction", trail = { "Auction", "Buy " .. name(p.id) },
		back = function() if WC.Companion.ShowTab then WC.Companion.ShowTab("Auction") end P().draw() end })
end

-- triangle: put it on a shopping list (an errand ticking itself when bought), its page
function X.Menu()
	local out = {}
	local p = top()
	if p and p.kind == "buy" then
		local L = ladderOf(p)
		local n = L.commodity and B.Sum(L.rungs, p.sel) or 1
		if WC.Errands and WC.Errands.Add and n > 0 then
			out[#out + 1] = { ("Put %d on a shopping list"):format(n), function()
				local ok, why = pcall(WC.Errands.Add, { text = ("Buy %d %s"):format(n, name(p.id)), item = p.id,
					place = { nearest = "auction" }, done = { bought = { item = p.id, count = n } } })
				if not ok or not why then WC.Say(("Not put on the list: %s"):format(tostring(why))) end
				P().draw()
			end }
		end
		out[#out + 1] = { "Its page", function() X.about(p) end }
		if WC.Market.Open() then out[#out + 1] = { "Ask the house again", function() X.read(p) P().draw() end } end
	end
	out[#out + 1] = { "Refresh", function() P().draw() end }
	return out
end

-- typing in Find: a box of ours over the row (Simple Controller: Keyboard names it safe)
X.box = CreateFrame("EditBox", "WowCompanionAuctionFindBox", UIParent, "InputBoxTemplate")
X.box:SetAutoFocus(false)
X.box:SetMaxLetters(60)
X.box:Hide()
function X.done()
	if not X.typing then return end
	X.typing = false
	X.box:ClearFocus()
	X.box:Hide()
	if X.shown() then P().draw() end
end
X.box:SetScript("OnTextChanged", function(self)
	local p = top()
	if not (X.typing and p and p.set == "find") then return end
	p.query = self:GetText()
	P().draw()
end)
X.box:SetScript("OnEnterPressed", function() X.done() end)
X.box:SetScript("OnEscapePressed", function() X.done() end)
X.box:HookScript("OnEditFocusLost", function() X.done() end)
function X.type()
	local p = top()
	local b = X.typeRow
	if X.typing or not (p and b) then return end
	local w = WC.Companion.window and WC.Companion.window()
	if w then
		X.box:SetScale(w:GetEffectiveScale() / UIParent:GetEffectiveScale())
		X.box:SetFrameStrata(w:GetFrameStrata())
		X.box:SetFrameLevel(w:GetFrameLevel() + 40)
	end
	X.box:ClearAllPoints()
	X.box:SetPoint("LEFT", b, "LEFT", 10, 0)
	X.box:SetPoint("RIGHT", b, "RIGHT", -10, 0)
	X.box:SetHeight(22)
	X.typing = true
	X.box:SetText(p.query or "")
	X.box:Show()
	X.box:SetFocus()
	if not WC.Mouse() then
		C_Timer.After(0, function()
			if X.typing and SimpleControllerKeyboard then SimpleControllerKeyboard.Edit(X.box, function() X.done() end) end
		end)
	end
end

-- The Compendium's item page opens a Buy page (its "Now" row), itself beneath
if WC.Companion.Opens then
	WC.Companion.Opens("buy", function(id, came)
		P().setAt("buying")
		X.nav = { { kind = "front", key = "front" } }
		startCatalogue()
		if WC.Companion.ShowTab then WC.Companion.ShowTab("Auction") end
		X.buy(id, { came = came })
	end)
end

-- the house's answers redraw the page; a held price counts down
local ev = CreateFrame("Frame")
for _, e in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "ITEM_DATA_LOAD_RESULT", "PLAYER_MONEY",
	"AUCTION_HOUSE_PURCHASE_COMPLETED", "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED" }) do ev:RegisterEvent(e) end
ev:SetScript("OnEvent", function(_, e, a)
	if e == "AUCTION_HOUSE_SHOW" then X.visit = time() end
	if e == "ITEM_DATA_LOAD_RESULT" then
		if X.cat.items[a] then X.named(a) end
		return
	end
	local p = top()
	if p and p.kind == "buy" then
		if e == "AUCTION_HOUSE_PURCHASE_COMPLETED" or e == "COMMODITY_PURCHASE_SUCCEEDED" or e == "COMMODITY_PURCHASE_FAILED" then
			p.taken, p.sel = nil, nil
			X.read(p)
		elseif e == "AUCTION_HOUSE_SHOW" then
			X.read(p)
		elseif e == "AUCTION_HOUSE_CLOSED" then
			p.live, p.taken, p.asking = nil, nil, nil
		end
	end
	if X.shown() then P().draw() end
end)
local tick = 0
ev:SetScript("OnUpdate", function(_, dt)
	tick = tick + dt
	if tick < 1 then return end
	tick = 0
	local buy = WC.Trade.Pending and WC.Trade.Pending()
	if buy and buy.total and X.shown() then P().draw() end
end)
local M = WC.Module("AuctionBuyTab")
function M:Enable()
	self:On("AH_BUY", function() if X.shown() then P().draw() end end)
	self:On("MARKET_SCAN", function() startCatalogue() end)
end
