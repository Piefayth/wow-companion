-- The Counter's Buy door and what it leads to (player/research/ah-browse-buy-design-2026-12-04.md):
-- find from what was read, buy from what is live. Its places are pushed on the Counter tab's stack
-- (AuctionCounter.lua, WC.ToolPage): the front (Find, what other addons offer (X.Offer), wanted, recent, the house's
-- shelves, under usual, most sold, bought this visit), a list of items, and one item's Buy page: a
-- buy panel (a commodity: how many, and Buy with its sum, the ladder beside them; an item: its
-- actual listings, each a row; one press buys). The rules are
-- AuctionBuy.lua's (pure); every spend is the player's press through Market's one purchase path
-- (Trade.lua's PurchaseModel: one purchase open, never sent twice, never past the gold).
-- Away from the house every screen is the same and read-only.
-- Every list is whole (Style.List makes frames only for the rows in view): a list is a walk down one
-- of the catalogue's orders (sorted a slice a frame, background work), its rows made a slice a frame.
-- A shelf's items have seven views (Style.Chips: Usable, My level, Cheapest, Level, Most up, Most sold, Name; gear
-- opens on Usable). At the house, the house is asked too (WC.Trade.Browse): every shelf's place entered
-- (a class, a kind, a slot: AuctionBuy's Filters, Blizzard's categories' filters), Find's words let go of; its answers join the catalogue as each browse ends, and the shelves are Blizzard's classes and
-- kinds whatever the read held, so a house never read is browsed as well.
-- In full (moved from CLAUDE.md, 2026-12-06): `AuctionBuying.lua` Buy (find from what was read: its
-- first row a field, cross focusing a box over it, the words' matches under it on the same page,
-- circle clearing them; matched among the catalogue's names, each asked of the game once as the read's
-- catalogue is built and filled in as it arrives (a name asked per letter matched only what the client
-- had cached: a different subset each time, 2026-12-05), a slice a frame, every match, under its kind
-- of match along the most-sold order (never sorted), narrowing from the last matches as letters are
-- added; the box living while its row is on screen; what other addons offer, wanted (errands that are
-- purchases), recent, shelves (levels: Blizzard's item classes, a class's kinds, what is worn by slot;
-- a level with one group passed over; a shelf's items with five views, `Style.Chips`: Usable
-- (`C_PlayerInfo.CanUseItem`, its class's proficiency, and no more than this level), My level (exactly
-- this level), Cheapest, Most sold, Name; gear opens on Usable), under usual, most sold, every list
-- whole (no cut: `Style.List` makes frames only for what is in view); a catalogue of the read built a
-- slice a frame, its orders (name, most sold, cheapest, under usual) sorted a slice a frame
-- (`AuctionBuy.Sorting`) and again as names arrive, each list a walk down one made a slice a frame,
-- one row an item shared by every list; buy from what is live, on a buy panel the pad and the mouse
-- use alike (the ladder as rows, a unit a press, was a controller-only trick, the player, 2026-12-05):
-- a commodity's stops are Quantity (a number in a field cell, `Style.NumberField`: left and right one
-- fewer or more, cross or a click types it) and Buy with its sum; the ladder is information beside
-- them, the rungs that many reach lit; one press buys (`WCAHPrice` with the sum shown,
-- `PurchaseModel`'s expect: a quote within it is bought by that press, a dearer one held, the row's
-- sum the house's with its seconds, the next press buying at it); an item that is not a commodity is
-- its actual listings, each a row with what differs (its price, how many alike, its seller when the
-- house gives one, time left; beside it gear against what is worn; the listings standing while the
-- house is read again, less what was bought), one press on the one chosen
-- (`WCAHBuyListing`); few words: a row whose press cannot act now is dim, why asked of the press's own
-- question (`WC.Trade.CanBuy`: not here, another press out, short of gold) and said where cross is, a
-- purchase's answer that row's own for a moment, every refusal of the house in words; a look asks the house for more rows a few batches
-- deep (`look.full`) and is dropped when a purchase, post or cancel of ours changed it
-- (`WC.Trade.Stale`), so the page asks again; away from the house read only)
local B = WC.AuctionBuy
local X = {}
WC.AuctionBuying = X

local function T() return WC.Trade end
local function Mk() return WC.Market end
local function money(c) return WC.AuctionMoney(c or 0) end
local function ago(t) return t and WC.Style.Ago(t) or "never read" end
X.ago = ago
local function house() return Mk().Open() or Mk().Home() end
local function open() return Mk().Open() ~= nil end
-- the packed answer (WowCompanion_Items: the game's own, in English) on a client in English
local function packed(id)
	local locale = GetLocale()
	if WowCompanionItems and (locale == "enUS" or locale == "enGB") then return WowCompanionItems.Get(id) end
end
-- an item's name, quality and the level it needs: the game's answer when it holds the item (asked
-- with nothing sent to the server), else the packed one, else what the game says now (its asking the
-- server for it, as an uncached item's GetItemInfo does; nil until it has sent it)
local function nameOf(id)
	if C_Item.IsItemDataCachedByID(id) then
		local name, _, quality, _, level = C_Item.GetItemInfo(id)
		if name then return name, quality, level end
	end
	local name, quality, level = packed(id)
	if name then return name, quality, level end
	local asked, _, askedQuality, _, askedLevel = C_Item.GetItemInfo(id)
	return asked, askedQuality, askedLevel
end
-- an item's name; one the game has not sent is asked for, and the page drawn again when it arrives (a
-- listing's stayed "..." beside its named twin until something else drew the page, 2026-12-05)
local asked = {}
local function itemName(id)
	local name = nameOf(id)
	if not name and C_Item.RequestLoadItemDataByID then
		asked[id] = true
		C_Item.RequestLoadItemDataByID(id)
	end
	return name
end
local WAIT = "..." -- a name the game has not sent yet
X.itemName, X.WAIT = itemName, WAIT
local function itemIcon(id) return C_Item.GetItemIconByID(id) end
-- a gear version's name ("Spinel Ring of the Monkey"; bonus as the reads key it, "" the plain one): the
-- game's for its link, the page drawn again when one it has not sent arrives
local naming = {} -- itemID -> true: a version's name asked of the game
local versionNames = CreateFrame("Frame")
versionNames:RegisterEvent("GET_ITEM_INFO_RECEIVED")
versionNames:SetScript("OnEvent", function(_, _, id)
	if naming[id] then
		naming[id] = nil
		if X.tool then X.tool:Later() end
	end
end)
function X.VersionName(id, bonus)
	local name = C_Item.GetItemInfo(B.VersionLink(id, bonus))
	if not name then naming[id] = true end
	return name or WAIT
end

-- The catalogue of the house's newest read, built a slice a frame (thousands of items: one frame
-- would freeze): { [id] = { id, up (units listed), low (cheapest each), class, sub, slot (what is
-- worn: where), name, words } }
-- and the measures read with it, evidence per item (Market.Evidence: normal, perDay). cat.done once
-- built. An item's name (and its words, AuctionBuy.Words, what Find matches) is nameOf's: most of
-- a read's items are not in the client's cache (5,388 of 7,115 on 2026-12-05), so the packed answer
-- names them at once; an item it lacks, or every item on a client in another language, is asked of the
-- game once as the catalogue is built and filled in as it arrives (ITEM_DATA_LOAD_RESULT); cat.unnamed
-- holds those still coming, cat.unloadable those the game said it cannot load, cat.named every named
-- item's ID in the order it became one (it.namedAt its place there). Find never asks the game per
-- letter: it matched only the names cached at that moment, a different subset each time.
-- Once built, the catalogue's orders are sorted a slice a frame (B.Sorting), and again whenever names
-- have arrived since (a name decides a place by name): cat.orders.name (by name), .sold (most sold
-- first, then by name: Find's order within a match), .under (furthest under usual first, of those
-- under it); cat.ordered counts the sets of orders made, what a list's rows are kept by. A list is
-- then a walk down an order, never a sort of its own.
local cat = { at = nil, items = {}, order = {}, done = false, n = 0, unnamed = {}, waiting = 0, unloadable = 0, named = {}, version = 0,
	orders = nil, ordered = 0, live = 0 }
X.cat = cat
-- named: its words, and what is known of it with the name (the level it needs, its quality)
local function named(it, name, quality, level)
	it.name, it.words, it.level, it.quality = name, B.Words(name), level, quality
	cat.named[#cat.named + 1] = it.id
	it.namedAt = #cat.named
end
local function byName(a, b)
	if (a.name or "~") ~= (b.name or "~") then return (a.name or "~") < (b.name or "~") end
	return a.id < b.id
end
local function bySold(a, b)
	if (a.perDay or 0) ~= (b.perDay or 0) then return (a.perDay or 0) > (b.perDay or 0) end
	return byName(a, b)
end
local function under(it) return it.normal and it.low and it.low < it.normal end
local ORDERS = {
	{ "name", byName },
	{ "sold", bySold },
	-- cheapest buyout first; bid only (no buyout) last
	{ "cheap", function(a, b)
		local la, lb = a.low or math.huge, b.low or math.huge
		if la ~= lb then return la < lb end
		return byName(a, b)
	end },
	-- the level it needs, lowest first (one whose level the game has not sent last), then by name
	{ "needs", function(a, b)
		local la, lb = a.level or math.huge, b.level or math.huge
		if la ~= lb then return la < lb end
		return byName(a, b)
	end },
	-- most units up first, then by name
	{ "up", function(a, b)
		if a.up ~= b.up then return a.up > b.up end
		return byName(a, b)
	end },
	{ "under", function(a, b)
		local ra, rb = a.low / a.normal, b.low / b.normal
		if ra ~= rb then return ra < rb end
		return byName(a, b)
	end, under },
}
local sortOrders, enter -- below: the orders sorted again; an item entered
local sorting -- the orders being sorted: { jobs = { { key, job } }, named (the names they had), version }
-- the place shown drawn again when it lists the catalogue's items (a list, or the front's matches):
-- a name or a new order changes its rows, nothing else's
function X.Lists()
	local tool = X.tool
	local place = tool and tool:Top()
	if place and (place.lists or (place == X.front and X.query ~= "")) then tool:Later() end
end
local names = CreateFrame("Frame")
names:RegisterEvent("ITEM_DATA_LOAD_RESULT")
names:SetScript("OnEvent", function(_, _, id, success)
	if asked[id] then
		asked[id] = nil
		if X.tool then X.tool:Later() end
	end
	if not cat.unnamed[id] then return end
	local it = cat.items[id]
	local name, quality, level = nameOf(id)
	if name then named(it, name, quality, level)
	elseif success then return -- loaded but not yet readable: the game says again
	else cat.unloadable = cat.unloadable + 1 end
	cat.unnamed[id], cat.waiting = nil, cat.waiting - 1
	sortOrders()
	X.Lists()
end)
-- an item into the catalogue: what it is, its measures, its name (asked of the game when nameOf has none)
function enter(id, up, low, h)
	local _, _, _, slot, _, class, sub = C_Item.GetItemInfoInstant(id)
	local ev = Mk().Evidence(h, id)
	local it = { id = id, up = up, low = low, class = class, sub = sub, slot = slot,
		normal = ev and ev.normal, perDay = ev and ev.perDay }
	cat.items[id] = it
	cat.order[#cat.order + 1] = id
	local name, quality, level = nameOf(id)
	if name then named(it, name, quality, level)
	else
		cat.unnamed[id], cat.waiting = true, cat.waiting + 1
		C_Item.RequestLoadItemDataByID(id)
	end
	return it
end
-- what the house answered this visit (Trade.Browse) over the read: an item's units and cheapest as
-- the house lists them now, an item the read never held entered; the orders sorted again
local function joinBrowsed()
	if not cat.done then return end
	local changed = false
	for id, b in pairs(T().Browsed()) do
		local it = cat.items[id]
		-- an item with no buyout (bids alone) entered as one: up, its low nil
		if not it then
			it = enter(id, b.up, b.low, house())
			it.live, changed = b.at, true
		elseif it.live ~= b.at then
			it.up, it.low, it.live, changed = b.up, b.low, b.at, true
		end
	end
	if changed then
		cat.live = cat.live + 1
		-- a sort under way read the items as they were: begun again on them as they are (its comparisons
		-- across the change would disagree, and an item's cheapest may now be none)
		sorting = nil
		sortOrders()
		X.Lists()
	end
end
X.joinBrowsed = joinBrowsed

-- the background work here (the catalogue built, its orders sorted, a list's rows made, a search
-- matched) is Core's, in the frame's one budget for it (WC.Background); BUDGET is a page's own
-- first slice, made inside its draw
local BUDGET = 3
local build
local pending -- the read being built: { scan, ids, i }
local function startCatalogue()
	local h = house()
	local scan = h and Mk().Latest(h)
	if not scan then
		cat.done, cat.at = true, nil
		return sortOrders()
	end
	if cat.at == scan.taken and (cat.done or pending) then return end
	cat.at, cat.done, cat.items, cat.order, cat.n = scan.taken, false, {}, {}, 0
	cat.unnamed, cat.waiting, cat.unloadable, cat.named, cat.version = {}, 0, 0, {}, cat.version + 1
	cat.orders, sorting = nil, nil
	local ids = {}
	for id in pairs(scan.items) do ids[#ids + 1] = id end
	table.sort(ids)
	pending = { scan = scan, ids = ids, i = 1, h = h }
	WC.Background(build)
end
-- the orders sorted again: begun once the catalogue is built, and whenever names came since the last
function sortOrders()
	if sorting or not cat.done then return end
	if cat.orders and cat.orders.named == #cat.named and cat.orders.live == cat.live then return end
	local jobs = {}
	for i, o in ipairs(ORDERS) do jobs[i] = { key = o[1], o = o } end
	sorting = { jobs = jobs, named = #cat.named, version = cat.version, orders = { named = #cat.named, live = cat.live } }
	WC.Background(build)
end
-- each order's items gathered, sorted, then read off as IDs, a step at a time within stop
local function sortSome(stop)
	local s = sorting
	for _, j in ipairs(s.jobs) do
		if not j.job then
			if debugprofilestop() >= stop then return end
			local list, keep = {}, j.o[3]
			for _, id in ipairs(cat.order) do
				local it = cat.items[id]
				if not keep or keep(it) then list[#list + 1] = it end
			end
			j.job = B.Sorting(list, j.o[2])
		end
		while not j.job.out do
			if debugprofilestop() >= stop then return end
			B.SortSome(j.job, 400)
		end
		if not s.orders[j.key] then
			if debugprofilestop() >= stop then return end
			local ids = {}
			for i, it in ipairs(j.job.out) do ids[i] = it.id end
			s.orders[j.key] = ids
		end
	end
	sorting, cat.orders, cat.ordered = nil, s.orders, cat.ordered + 1
	X.Lists()
	sortOrders()
end
-- the catalogue built, then its orders sorted: done when neither is left
function build(stop)
	local p = pending
	if not p then
		if sorting then sortSome(stop) end
		return sorting == nil
	end
	while p.i <= #p.ids and debugprofilestop() < stop do
		local id = p.ids[p.i]
		-- every unit up; the cheapest of those with a buyout (none: bid only, low nil)
		local up, low = 0, nil
		for count, buyout in (p.scan.items[id] or ""):gmatch("([^,;]+),([^,;]+),[^;]*") do
			count, buyout = tonumber(count), tonumber(buyout)
			if count and buyout and count > 0 and buyout >= 0 then
				up = up + count
				if buyout > 0 then
					local each = math.floor(buyout / count)
					if not low or each < low then low = each end
				end
			end
		end
		if up > 0 then enter(id, up, low, p.h) end
		p.i = p.i + 1
		cat.n = p.i - 1
	end
	if p.i > #p.ids then
		pending, cat.done = nil, true
		joinBrowsed()
		sortOrders()
	end
	return false
end
-- built ahead, so Find and the lists are ready when opened: once the world is entered and at each
-- scan kept (a page that opens while it builds shows the bar)
local warm = CreateFrame("Frame")
warm:RegisterEvent("PLAYER_ENTERING_WORLD")
warm:SetScript("OnEvent", function(self)
	self:UnregisterEvent("PLAYER_ENTERING_WORLD")
	startCatalogue()
end)
-- how far the catalogue is (built, then its first orders sorted), nil once it can be listed
function X.Reading()
	startCatalogue()
	if cat.done and cat.orders then return nil end
	local total = pending and #pending.ids or #cat.order
	if not cat.done then return cat.n, 2 * total end
	local share = 0
	for _, j in ipairs(sorting and sorting.jobs or {}) do share = share + (j.job and j.job.share or 0) / #sorting.jobs end
	return total + math.floor(share * total), 2 * total
end

-- A sum of money to set, a row (a Sell page's price, a bid): its value on the row (opts.right, else
-- the sum), left and right its own step when it has one (opts.step, opts.stepWords); cross Sets it,
-- its three coins side by side (Style.MoneyField) and the d-pad its own until circle: left and right
-- the coin, up and down one fewer or more of it, cross types the coin's number. X.MoneyRow(tool, key,
-- name, have, set, coin, opts) -> the row; set(copper) at a change; coin a table { i } the place keeps,
-- the coin chosen
local WORTH = { 10000, 100, 1 } -- a gold, a silver, a copper
function X.MoneyRow(tool_, key, name, have, set, coin, opts)
	opts = opts or {}
	local row = { key = key, name = name, right = opts.right or money(have), inline = true }
	local function part(i) return i == 1 and math.floor(have / 10000) or math.floor(have / WORTH[i]) % 100 end
	local function setCoin(i, n)
		local to = have + (n - part(i)) * WORTH[i]
		if to >= 1 then set(to) end
	end
	local function typeCoin()
		WC.ToolType(tool_, key, "", function(text)
			local n = tonumber(text)
			if n and n >= 0 and n == math.floor(n) then setCoin(coin[1], n) end
		end, function(r) return r.money and r.money.cells[coin[1]] end)
	end
	if tool_.editing == key then
		row.money = { copper = have, active = coin[1],
			onCell = function(i)
				coin[1] = i
				tool_:Draw()
				typeCoin()
			end,
			onWheel = function(i, dir)
				coin[1] = i
				setCoin(i, part(i) + dir)
				tool_:Draw()
			end }
		row.edit = { leftRight = "Coin", upDown = "Fewer / more", move = function(dx, dy)
			if dx ~= 0 then coin[1] = math.max(1, math.min(3, coin[1] + dx)) else setCoin(coin[1], part(coin[1]) - dy) end
		end }
		if WC.CanType() then row.press = { words = "Type", fn = typeCoin } end
	else
		row.step, row.stepWords = opts.step, opts.stepWords
		row.press = { words = "Set", fn = function()
			-- the coin the sum is counted in: its largest
			coin[1] = have >= 10000 and 1 or have >= 100 and 2 or 3
			tool_:Edit(key)
		end }
	end
	return row
end

-- what was bought this visit (the trade record's, since the house last opened), newest first
local visitAt = 0
local ev = CreateFrame("Frame")
ev:RegisterEvent("AUCTION_HOUSE_SHOW")
ev:SetScript("OnEvent", function() visitAt = time() end)
local function boughtThisVisit()
	local out = {}
	local list = T().Record()
	for i = #list, 1, -1 do
		local t = list[i]
		if t.at < visitAt then break end
		if t.ev == "bought" then out[#out + 1] = t end
	end
	return out
end

-- the items whose Buy page was last opened, newest first (derived from what the player did; never
-- added to by hand: no favourites)
local function recent()
	WowCompanionBagsDB.recent = WowCompanionBagsDB.recent or {}
	return WowCompanionBagsDB.recent
end
local function remember(id)
	local r = recent()
	for i = #r, 1, -1 do if r[i] == id then table.remove(r, i) end end
	table.insert(r, 1, id)
	for i = #r, 15, -1 do r[i] = nil end
end

-- what other addons offer to buy (X.Offer), each source's rows under its label, in the order offered
local offers, labels = {}, {}
-- An addon offers items to buy on the front, under its label (said as given; offered again, it
-- replaces that label's source; rows nil removes it): rows() -> { { id, units, limit (copper each,
-- the most its Buy page will pay; nil: none) } ... }, asked at each draw
function X.Offer(label, rows)
	if not offers[label] then labels[#labels + 1] = label end
	offers[label] = rows
end
-- every source's rows now: { { label, rows } ... }, a source with none left out
local function offered()
	local out = {}
	for _, label in ipairs(labels) do
		local rows = offers[label] and offers[label]()
		if rows and #rows > 0 then out[#out + 1] = { label = label, rows = rows } end
	end
	return out
end
-- every open errand that is a purchase, with what is left of it (the shopping list)
local function wanted()
	local out = {}
	local E = WC.Errands
	if not E then return out end
	for _, e in ipairs(E.List()) do
		for _, w in ipairs(E.Wanted(e)) do out[#out + 1] = { id = w.id, units = w.units, text = e.plan or e.text } end
	end
	return out
end

-- A list of items (Find, a shelf, under usual, most sold, all recent): its rows, each an item to buy,
-- its name the catalogue's when it has one (asked of the game only for a row made, never for a list).
-- Every list is whole (Style.List makes frames only for the rows in view).
local buyPlaces = {} -- id -> its Buy page, one a session (a list of thousands made a page a row at each draw)
local function buyPlace(id)
	local place = buyPlaces[id]
	if not place then
		place = X.BuyPlace(id)
		buyPlaces[id] = place
	end
	return place
end
-- An item's row is made as its key and how it speaks (says(id) -> detail, right); its words, icon
-- and Buy page are made when first asked, which is when it is laid or drawn (a list of thousands
-- made every row's words at once: 25 ms in a frame). A name still to come is asked each time.
local ASK = {
	name = function(r)
		local it = cat.items[r.id]
		return (it and it.name) or itemName(r.id) or WAIT
	end,
	icon = function(r) return itemIcon(r.id) end,
	tip = function(r) return "item:" .. r.id end,
	go = function(r) return buyPlace(r.id) end,
	detail = function(r) return (r.says(r.id)) end,
	right = function(r) return select(2, r.says(r.id)) end,
}
local ROW = { __index = function(r, k)
	local ask = ASK[k]
	if not ask then return nil end
	local v = ask(r)
	-- a name still to come is asked again; once come, kept
	if v ~= WAIT then rawset(r, k, v) end
	return v
end }
local function itemRow(id, says)
	return setmetatable({ key = "item:" .. id, id = id, says = says }, ROW)
end
local function upSays(id)
	local it = cat.items[id]
	return ("%s up"):format(WC.Style.Count(it.up)), it.low and money(it.low) or "bid only"
end
-- one row an item says "N up" with, made once a catalogue (and again when the house's answers change
-- it) and shared by every list that shows it
-- (thousands made again at each letter typed were a collector's pause in the frame)
local upRows = {}
local function upRow(it)
	if upRows.version ~= cat.version or upRows.live ~= cat.live then upRows = { version = cat.version, live = cat.live } end
	local row = upRows[it.id]
	if not row then
		row = itemRow(it.id, upSays)
		upRows[it.id] = row
	end
	return row
end
-- the read being built and its orders sorted, as a bar under the band
local function progress()
	local n, total = X.Reading()
	-- no bar before its first step: an empty "0 of N" read as stuck (visual critique r3)
	if n and n > 0 then return n, total, ("%d%%"):format(math.floor(100 * n / math.max(1, total))) end
end
-- the newest read's age, said once ("56 min ago"; "never read")
local function readAge()
	local scan = Mk().Latest(house())
	return scan and ago(scan.taken) or "never read"
end
-- A list's rows are made a slice a frame (a shelf of the whole read was 10 ms in one): its set()
-- runs as a coroutine that gives way (making's slice, asked at each item it walks) when the frame's
-- BUDGET is spent, and goes on on the frames after; the place shows the bar meanwhile.
local making, deadline -- the rows being made: { co, rows once made, done, total }; its slice's end
local function slice(done, total)
	if deadline and debugprofilestop() > deadline then
		making.done, making.total = done, total
		coroutine.yield()
	end
end
local maker = {} -- maker.m: the rows being made on the frames after
local makeOn
-- until stop; later: on a frame after the place asked, so the place is drawn again with them
local function make(m, later, stop)
	making, deadline = m, stop or (debugprofilestop() + BUDGET)
	local ok, rows, items, counts = coroutine.resume(m.co)
	making, deadline = nil, nil
	if coroutine.status(m.co) ~= "dead" then return WC.Background(makeOn) end
	if not ok then
		m.rows = {}
		return geterrorhandler()(rows)
	end
	m.rows, m.items, m.counts, m.last = rows, items, counts, nil
	if later then X.Lists() end
end
function makeOn(stop)
	local m = maker.m
	if not m or m.rows then return true end
	make(m, true, stop)
	return m.rows ~= nil
end
-- A place listing items: set() -> its rows, made once a set of orders (cat.ordered) and kept
-- A list of items has its views (viewed: the one it opens on): set(view) -> its rows, and whether
-- they are items (a shelf above its leaves lists kinds, with no views)
-- Rows made again (names come, the house's answers joined, another view or order chosen) are made
-- behind the ones shown: the place shows its last rows, whichever view's, until the new ones are done,
-- and the bar only when it has shown none yet (each
-- remaking showed the bar: ten on one shelf as names and answers came, 2026-12-06).
-- A list with views turns round with square (Reverse): every view's order backwards, the chosen chip
-- marked (Style.Chips' sort arrow); what an order cannot place (UNKNOWN) stays last either way.
local function listPlace(id, title, set, viewed)
	local kept, view, reversed = {}, viewed, false
	local shown -- the rows last shown, whichever view: what stands while another view's are made
	local place
	local reverse = { words = "Reverse", fn = function() reversed = not reversed end }
	local function current()
		if X.Reading() then return nil end
		local slot = (view or 1) .. (reversed and ":reversed" or "")
		local m = kept[slot]
		if not m or m.version ~= cat.version or m.ordered ~= cat.ordered or m.open ~= open() then
			-- what stands meanwhile: this view's last rows, else the last shown of any (a view chosen the
			-- first time showed the bar and moved the page under it: "it needs to be very stable", the
			-- player, 2026-12-06)
			local again = m and (m.rows and m or m.last)
			local last = again or shown
			m = { version = cat.version, ordered = cat.ordered, open = open(), last = last,
				co = coroutine.create(function() return set(view, reversed) end) }
			kept[slot] = m
			maker.m = m
			-- a list first asked for (this view, this order) has its first slice in this draw, to show its
			-- rows at once; a list made again behind its own rows waits for the background's turn (its
			-- slice in the draw too stacked two budgets in one frame: 7.7 ms as an answer joined, 2026-12-06)
			if again then WC.Background(makeOn) else make(m) end
		end
		local now = m.rows and m or m.last or m
		if now.rows then shown = now end
		return now
	end
	place = { id = id, title = title, lists = true, head = function() return money(GetMoney()), readAge() end,
	views = viewed and function()
		local m = current()
		if not (m and m.rows and m.items) then return nil end
		return X.Views(view, function(key) view = key end, m.counts, reversed)
	end,
	progress = function()
		local m = current()
		if m and not m.rows and (m.done or 0) > 0 then
			return m.done, m.total, ("%d%%"):format(math.floor(100 * m.done / math.max(1, m.total)))
		end
		return progress()
	end,
	items = function()
		local m = current()
		-- square turns a list of items round (a list of kinds has no order of its own to turn)
		place.square = viewed and m and m.items and reverse or nil
		return m and m.rows or {}
	end, empty = "No matches", panel = function(tool, item)
		X.Preview(tool, item and item.key and tonumber(item.key:match("^item:(%d+)$")))
	end }
	return place
end
-- what each order cannot place, last in it: an item whose level, or name, the game has not sent
local UNKNOWN = { needs = function(it) return it.level == nil end, name = function(it) return it.name == nil end,
	cheap = function(it) return it.low == nil end }
-- the items of an order (cat.orders) that keep(it) holds, as rows (row(it) makes one); reversed, the
-- placed ones from its end, what it cannot place still last (B.Backwards)
local function walk(order, keep, row, reversed)
	local out = {}
	local ids = cat.orders and cat.orders[order] or {}
	local n = #ids
	local unknown = UNKNOWN[order]
	local at = reversed and B.Backwards(ids, unknown and function(id) return unknown(cat.items[id]) end) or nil
	for i = 1, n do
		local it = cat.items[ids[at and at(i) or i]]
		if not keep or keep(it) then out[#out + 1] = row(it) end
		slice(i, n)
	end
	return out
end

-- The search: the front's first row is a field, and cross makes it a box in place (WC.ToolType, Core's
-- Typing.lua). Each letter puts the read's named items it matches (exact word starts, AuctionBuy.Match)
-- in the front's rows under the field, on the same page; circle clears the words, the front's own rows
-- back. The same box types a Sell page's price and quantity.
X.query = ""
local canType = WC.CanType
-- the words let go of at the house: the house asked for what it lists by them (what was listed since
-- the read, or a house never read), its answers joining the catalogue
local asked
local function focus(tool)
	WC.ToolType(tool, "find", X.query, function(text) X.query = text end, nil, function()
		if open() and X.query ~= "" and X.query ~= asked then
			asked = X.query
			T().Browse({ words = X.query })
		end
	end)
end
-- The read's named items the words match, every one, in AuctionBuy's order (B.Before: the match,
-- then most sold, then the name): a walk down the most-sold order (cat.orders.sold), each match's row
-- put under its kind of match, so no sort is ever made of them. Matched a slice a frame (a job, the
-- find below; a first letter matches most of a read: 7,000 matched in one frame were 9 to 20 ms a
-- letter), the rows of the last words shown whole until the new ones are done, the page drawn again
-- then. Its work is bounded by what changed: words that only narrow the last ones (B.Narrows: a
-- letter or a word more) are matched among the last matches and the items named since (namedAt past
-- shown.n), never the whole read again.
local shown = { version = -1, ordered = -1, words = {}, query = nil, ids = nil, n = 0, rows = {} }
local job
local function find(stop)
	local j = job
	if not j then return true end
	local list, q, only, since = j.list, j.words, j.only, j.since
	while j.i <= #list and debugprofilestop() < stop do
		local id = list[j.i]
		j.i = j.i + 1
		local it = cat.items[id]
		local m = it and it.words and (not only or only[id] or (it.namedAt or 0) > since) and B.Match(it.words, q)
		if m then
			j.ids[id] = true
			local b = j.kinds[m]
			b[#b + 1] = upRow(it)
		end
	end
	if j.i <= #list then return false end
	local rows = {}
	for _, b in ipairs(j.kinds) do for _, row in ipairs(b) do rows[#rows + 1] = row end end
	shown.version, shown.ordered, shown.words, shown.query, shown.ids, shown.n = j.version, j.ordered, q, j.query, j.ids, j.n
	shown.rows = rows
	job = nil
	if X.tool then X.tool:Later() end
	return true
end
-- the rows for the words typed (those shown until the new ones are matched), and whether the words'
-- own are still being matched
local function matches()
	local n = #cat.named
	if shown.query == X.query and shown.version == cat.version and shown.ordered == cat.ordered and shown.n == n then
		return shown.rows, false
	end
	-- a job under way for these words runs to its end: names arriving meanwhile are the next one's
	if not (job and job.query == X.query and job.version == cat.version and job.ordered == cat.ordered) then
		local q = B.Words(X.query)
		local narrows = shown.ids and shown.version == cat.version and B.Narrows(shown.words, q)
		job = { query = X.query, words = q, version = cat.version, ordered = cat.ordered, n = n,
			list = cat.orders and cat.orders.sold or {}, i = 1, ids = {}, kinds = { {}, {}, {} },
			only = narrows and shown.ids or nil, since = narrows and shown.n or 0 }
		WC.Background(find)
	end
	return shown.rows, true
end
local function underSays(id)
	local it = cat.items[id]
	return ("usual %s"):format(money(it.normal)), money(it.low)
end
local function soldSays(id)
	local it = cat.items[id]
	return ("about %s a day"):format(WC.Style.Count(it.perDay)), it.low and money(it.low) or "bid only"
end
local function recentSays(id)
	local it = cat.items[id]
	if not it then return "none up at the read" end
	return upSays(id)
end
local underPlace = listPlace("under", "Under usual", function()
	return walk("under", nil, function(it) return itemRow(it.id, underSays) end)
end)
local soldPlace = listPlace("sold", "Most sold", function()
	return walk("sold", function(it) return (it.perDay or 0) > 0 end,
		function(it) return itemRow(it.id, soldSays) end)
end)
local recentPlace = listPlace("recent", "Recent", function()
	local out = {}
	for _, id in ipairs(recent()) do out[#out + 1] = itemRow(id, recentSays) end
	return out
end)
-- The shelves: the house's read by what an item is, a level a place (cross in, circle back; the
-- player, 2026-12-04: a set to pick one of is a level, never a row that opens). Blizzard's item
-- classes in its order, then a class's kinds (its subclasses), then, for what is worn, the slot;
-- a level with one group or none is passed over, so every place is a real choice or the items
-- themselves, by name.
local function shelfName(class) return (C_Item.GetItemClassInfo and C_Item.GetItemClassInfo(class)) or ("Class " .. class) end
local LEVELS = {
	function(it) return it.class, shelfName(it.class) end,
	function(it) return it.sub, C_Item.GetItemSubClassInfo and C_Item.GetItemSubClassInfo(it.class, it.sub) end,
	function(it)
		local slot = B.SlotKey(it.slot)
		return slot, _G[slot]
	end,
}
local shelfRows
-- A list's views (Style.Chips along its top, left and right): each a whole way of reading it.
-- Usable: what this character can use now (its class can, C_PlayerInfo.CanUseItem, and it needs no
-- more than this level; an item whose level the game has not sent is not known usable); My level:
-- usable and needing this level exactly. Both cheapest first. A view holding nothing is dim.
local VIEWS = { { key = "usable", name = "Usable" }, { key = "level", name = "My level" }, { key = "cheap", name = "Cheapest" },
	{ key = "needs", name = "Level" }, { key = "up", name = "Most up" }, { key = "sold", name = "Most sold" }, { key = "name", name = "Name" } }
local function usable(it)
	return it.level ~= nil and it.level <= UnitLevel("player") and C_PlayerInfo.CanUseItem(it.id) and true or false
end
local function atLevel(it) return it.level == UnitLevel("player") and usable(it) end
local HOLDS = { usable = usable, level = atLevel }
local ORDER_OF = { usable = "cheap", level = "cheap", cheap = "cheap", needs = "needs", up = "up", sold = "sold", name = "name" }
function X.Views(chosen, pick, counts, reversed)
	local chips = {}
	for i, v in ipairs(VIEWS) do chips[i] = { key = v.key, name = v.name, dim = counts and counts[v.key] == 0 } end
	return { chips = chips, chosen = chosen, pick = pick, reversed = reversed }
end
-- a list's rows in a view: keep's items, held by the view and in its order; and how many each view
-- that holds fewer would hold (its dim)
local function viewRows(view, keep, reversed)
	local holds = HOLDS[view]
	local rows = walk(ORDER_OF[view] or "name", function(it) return keep(it) and (not holds or holds(it)) end, upRow, reversed)
	local counts = { usable = 0, level = 0 }
	for i, id in ipairs(cat.order) do
		local it = cat.items[id]
		if keep(it) and usable(it) then
			counts.usable = counts.usable + 1
			if it.level == UnitLevel("player") then counts.level = counts.level + 1 end
		end
		slice(i, #cat.order)
	end
	return rows, true, counts
end
X.viewRows = viewRows
-- gear opens on what can be worn; everything else by name
local function shelfView(id)
	local class = tonumber(id:match("^shelves:(%d+)") or "")
	return (class == Enum.ItemClass.Weapon or class == Enum.ItemClass.Armor) and "usable" or "name"
end
-- ask: what of Blizzard's categories the place is ({ class, sub, slot }); at the house every shelf's
-- place asks the house for its items as it is entered (Trade.Browse: what was listed since the read, or a house
-- never read), and the classes and their kinds are Blizzard's whole list, whatever the read held
local function shelfPlace(id, title, within, depth, ask)
	local place = listPlace(id, title, function(view, reversed) return shelfRows(id, within, depth, view, ask, reversed) end,
		id ~= "shelves" and shelfView(id) or nil)
	-- the house asked at every level, as Blizzard's categories are: a class, a kind, a slot
	place.enter = function()
		local filters = B.Filters(ask, Enum.InventoryType)
		if open() and filters then T().Browse({ filters = filters }) end
	end
	return place
end
-- the groups a level starts with at the house: Blizzard's classes, a class's kinds
local function seeded(depth, ask)
	if not open() then return {} end
	if depth == 1 then
		local out = {}
		for _, c in ipairs(B.SHELVES) do out[#out + 1] = { key = c, name = shelfName(c) } end
		return out
	end
	if depth == 2 and ask and ask.class and C_AuctionHouse.GetAuctionItemSubClasses then
		local out = {}
		for _, sub in ipairs(C_AuctionHouse.GetAuctionItemSubClasses(ask.class) or {}) do
			out[#out + 1] = { key = sub, name = C_Item.GetItemSubClassInfo(ask.class, sub) or tostring(sub) }
		end
		return out
	end
	return {}
end
function shelfRows(id, within, depth, view, ask, reversed)
	local level = LEVELS[depth]
	if not level then return viewRows(view or "name", within, reversed) end
	local groups, order = {}, {}
	for _, g in ipairs(seeded(depth, ask)) do
		g.n = 0
		groups[g.key] = g
		order[#order + 1] = g
	end
	for i, cid in ipairs(cat.order) do
		slice(i, #cat.order)
		local it = cat.items[cid]
		if within(it) then
			local key, name = level(it)
			if key and key ~= "" then
				local g = groups[key]
				if not g then
					g = { key = key, name = name or tostring(key), n = 0 }
					groups[key] = g
					order[#order + 1] = g
				end
				g.n = g.n + 1
			end
		end
	end
	-- one group or none: no choice to make here, the next level's
	if #order < 2 then return shelfRows(id, within, depth + 1, view, ask, reversed) end
	if depth == 1 then table.sort(order, function(a, b) return B.ShelfOrder(a.key, b.key) end)
	else table.sort(order, function(a, b) return a.name < b.name end) end
	local rows = {}
	for _, g in ipairs(order) do
		local key = g.key
		local below = { class = ask and ask.class, sub = ask and ask.sub, slot = ask and ask.slot }
		if depth == 1 then below.class = key elseif depth == 2 then below.sub = key else below.slot = key end
		rows[#rows + 1] = { key = ("%s:%s"):format(id, tostring(key)), name = g.name, right = g.n > 0 and WC.Style.Count(g.n) or nil,
			go = shelfPlace(("%s:%s"):format(id, tostring(key)), g.name, function(it)
				return within(it) and (level(it)) == key
			end, depth + 1, below) }
	end
	return rows
end
local shelvesPlace = shelfPlace("shelves", "Shelves", function(it) return it.class ~= nil end, 1, {})

-- An item's picture: its chart over the read's top rungs
function X.Preview(tool, id)
	if not id then return tool:Lines({}) end
	local h = house()
	local reads = {}
	for _, r in ipairs(Mk().Series(h, id)) do reads[#reads + 1] = { t = r.taken, low = r.low > 0 and r.low or nil, gone = r.gone } end
	tool:ShowChart(#reads > 0)
	if #reads > 0 then
		tool.chart:Plot(reads, nil, nil, 14 * 86400, time(), false)
	end
	local scan = Mk().Latest(h)
	local rungs = B.FromScan(scan and scan.items[id])
	-- the item itself is the panel's block (the row's tip), the one place it is named
	local lines = {}
	for i = 1, math.min(3, #rungs) do
		lines[#lines + 1] = { text = ("%s   x%s"):format(money(rungs[i].each), WC.Style.Count(rungs[i].count)) }
	end
	if #rungs > 3 then lines[#lines + 1] = { text = ("%d more prices"):format(#rungs - 3), kind = "dim" } end
	local bidOnly = B.BidOnly(scan and scan.items[id])
	if bidOnly > 0 then lines[#lines + 1] = { text = "Bid only", value = "x" .. WC.Style.Count(bidOnly) } end
	local e = Mk().Evidence(h, id)
	if e and e.normal then lines[#lines + 1] = { text = "Usual", value = money(e.normal) } end
	if e and e.perDay and e.perDay > 0 then lines[#lines + 1] = { text = "Leaving a day", value = WC.Style.Count(e.perDay) } end
	local have = C_Item.GetItemCount(id, true)
	if have > 0 then lines[#lines + 1] = { text = "You have", value = WC.Style.Count(have) } end
	tool:Lines(lines)
end

-- One item's Buy page ---------------------------------------------------------------------------
local looking = {} -- id -> true while a look is out
-- the house asked for an item's listings, once while a look of it is out
-- (every version's: Trade's LookItem, each version's key as a browse listed it)
local function ask(id)
	if not open() or looking[id] then return end
	looking[id] = true
	T().LookItem(id, function()
		looking[id] = nil
		if X.tool then X.tool:Later() end
	end)
end
local function live(id)
	local l = open() and T().FreshItem(id, 60)
	if l then return l end
	-- a look that read nothing is asked again only by Refresh (square), never at every draw
	if not T().FailedItem(id) then ask(id) end
end
-- a weapon or armour: sold a listing at a time, its page its listings (by its class, instant and local)
local function isGear(id)
	local _, _, _, _, _, class = C_Item.GetItemInfoInstant(id)
	return class == Enum.ItemClass.Weapon or class == Enum.ItemClass.Armor
end

-- what a listing changes against what is worn in its slot, in stat words
local function against(link)
	local out = {}
	local slot = link and C_Item.GetItemInventoryTypeByID and C_Item.GetItemInventoryTypeByID(link)
	local worn = slot and GetInventoryItemLink("player", ({ [1] = 1, [2] = 2, [3] = 3, [5] = 5, [6] = 6, [7] = 7, [8] = 8,
		[9] = 9, [10] = 10, [16] = 15, [20] = 5 })[slot] or 0)
	local a = link and C_Item.GetItemStats(link) or {}
	local b = worn and C_Item.GetItemStats(worn) or {}
	local keys = {}
	for k in pairs(a) do keys[k] = true end
	for k in pairs(b) do keys[k] = true end
	for k in pairs(keys) do
		local diff = (a[k] or 0) - (b[k] or 0)
		if diff ~= 0 then out[#out + 1] = ("%+d %s"):format(diff, _G[k] or k) end
	end
	table.sort(out)
	return out, worn
end

local MINE, BRONZE = WC.Style.GOLD, WC.Style.BRONZE_LIT -- yours; a rung bought through
local REFUSED_NAMES = {}
for k, v in pairs(Enum.AuctionHouseError or {}) do REFUSED_NAMES[v] = k end

-- One item's Buy page: a buy panel, the same for the pad and the mouse (the player, 2026-12-05: the
-- ladder as rows, a unit a press, was "a controller-only trick"). A commodity: Quantity (a number
-- in a field: left and right one fewer or more, cross types it; the mouse clicks and wheels it) and
-- Buy with its sum; the ladder is information beside them, the rungs that many reach lit. One press
-- buys: it asks the house's price and buys when it is no more than the sum shown (PurchaseModel's
-- expect); a dearer price is held, the row's sum the house's with its seconds, and the next press
-- buys at it. An item that is not a commodity: its actual listings, each a row to pick with what
-- is its own (its version, its time left), the same one press on the one chosen. Few words: the
-- sum is on the Buy row, a Buy that cannot act now is dim (WC.Trade.CanBuy), a purchase's answer the row's own for a
-- moment. opts: { units (opened at that many), limit (a plan's: the ladder stops there) }
function X.BuyPlace(id, opts)
	opts = opts or {}
	local n = opts.units or 1 -- how many of a commodity
	local since = time() -- the page's own purchases are those from its opening on
	local place = { id = "buy:" .. id, title = itemName(id) or WAIT,
		enter = function()
			since = time()
			remember(id)
		end,
		icon = function() return itemIcon(id) end,
		-- the page is one item's: under the panel's facts wherever the row lit has no item of its own
		-- (a commodity's Quantity and Buy)
		tip = function() return "item:" .. id end }
	local function leave()
		local p = T().Pending()
		if p and p.id == id and p.state ~= "sent" then T().CancelPurchase("left") end
	end
	place.leave, place.hidden = leave, leave
	-- The look the page shows, and the read: the fresh look, else at the house the last one shown while
	-- the house is read again (a look aged out, or dropped by a purchase of ours: the page asks again
	-- and what it showed stands meanwhile, less what was bought, the band saying it is reading); let go
	-- of when that read gave nothing. again: the look is the one kept
	local kept
	local function state()
		local l = live(id)
		if l then kept = l elseif not open() or T().FailedItem(id) then kept = nil end
		return l or kept, Mk().Latest(house()), l == nil and kept ~= nil
	end
	place.head = function()
		local l, scan, again = state()
		local gold = money(GetMoney())
		-- the house being read over the listings shown: they stand, the band says it is reading
		if again or (l and T().LookingItem(id)) then return gold, "reading" end
		if not l and open() and T().FailedItem(id) and not T().LookingItem(id) then return gold, "no answer" end
		if l then return gold, "live" end
		return gold, ago(scan and scan.taken)
	end
	-- what was just bought here, for a moment: the purchase's answer, on the row it was pressed on;
	-- and every auction bought since the page opened (auctionID -> true): gone from any look shown
	local function bought()
		local record = T().Record()
		local got, newest, gone = nil, true, {}
		for i = #record, 1, -1 do
			local t = record[i]
			if t.at < since then break end
			if t.ev == "bought" and t.id == id then
				if newest and time() - t.at <= 4 then got = t end
				newest = false
				if t.auction then gone[t.auction] = true end
			end
		end
		return got, gone
	end
	-- the house's last refusal of a purchase here, while it is news
	local function refused()
		local r = T().Refusal()
		if r and r.id == id and r.at and time() - r.at < 60 then return B.Refused(r.err, REFUSED_NAMES) end
	end
	-- square at the house: the house asked again now; the listings shown stay whole until the new look
	-- has ended (Trade's AH_LOOK then); no square while a look is out (it would ask nothing)
	local refresh = { words = "Refresh", fn = function() ask(id) end }
	-- One auction's Bid page (Blizzard's bid frame): the bid, a sum set as Sell's price is (X.MoneyRow),
	-- from the least the house takes (its minBid); then the bid itself, held as a buy is, at or over the
	-- buyout that buyout (WCAHBid), never when the high bid is already yours or the house takes none
	-- (Blizzard's own rule); beside them the high bid, the least next and the buyout. The auction as
	-- the item's look last read it, kept while the house is read again; gone only from a fresh look.
	local bidPlaces, bidAmounts, lastRead = {}, {}, {}
	local function auctionOf(auctionID)
		local l = live(id)
		if not l then
			local kept = lastRead[auctionID]
			if kept then return kept[1], kept[2] end
			return nil
		end
		local a, buyout
		for _, r in ipairs(l.rows or {}) do if r.auctionID == auctionID then a, buyout = r, r.each end end
		for _, b in ipairs(l.bids or {}) do if b.auctionID == auctionID then a = b end end
		lastRead[auctionID] = a and { a, buyout } or nil
		return a, buyout
	end
	local function bidPlace(auctionID)
		local bp = bidPlaces[auctionID]
		if bp then return bp end
		local coin = { 3 }
		bp = { id = "bid:" .. auctionID, title = "Bid", head = place.head, leave = place.leave, hidden = place.hidden,
			icon = place.icon, empty = "Gone: sold or ended" }
		-- the auction's own item (its link, a version's), under the panel's facts
		function bp.tip()
			local a = auctionOf(auctionID)
			return a and (a.link or "item:" .. id) or nil
		end
		function bp.items(tool_)
			bp.square = open() and refresh or nil
			local a, buyout = auctionOf(auctionID)
			if not a then return {} end
			bp.title = a.link or itemName(id) or WAIT
			local least = a.minBid or 0
			local amount = math.max(least, bidAmounts[auctionID] or least)
			local rows = { X.MoneyRow(tool_, "amount", "Bid", amount, function(to) bidAmounts[auctionID] = math.max(least, to) end, coin) }
			local pend = T().Pending()
			local sending = pend and pend.auctionID == auctionID and pend.state == "sent"
			local outright = buyout and amount >= buyout
			local press = { key = "place", name = outright and "Buy" or "Place bid", inline = true,
				right = sending and "Bidding" or money(outright and buyout or amount), wait = sending or nil }
			-- the bid, while one may be placed now: never over the player's own high bid, nor where the
			-- house takes none; else the purchase path's own question
			local highest = a.bidder ~= nil and a.bidder == UnitGUID("player")
			local cost = outright and buyout or amount
			-- held on the sum shown as the hold began (expect), let go once the house takes a message
			press.press = { words = outright and "Buy" or "Bid", secure = true, hold = WC.HOLD, expect = cost, ready = T().Ready,
				fn = function() T().Bid(auctionID, amount, id) end }
			press.cant = highest and "Yours" or least == 0 and "No bids" or select(2, T().CanBuy(id, 1, cost, cost, auctionID))
			-- the auction as this visit's search read it, or no bid: one kept from before the house was
			-- opened is read again first
			-- (a look that read nothing is asked again only by Refresh, square, never at every draw)
			if not press.cant and not T().Listed(auctionID) then
				if T().FailedItem(id) and not T().LookingItem(id) then
					press.cant = "No answer"
				else
					press.cant = "Reading"
					ask(id)
				end
			end
			rows[2] = press
			return rows
		end
		function bp.panel(t)
			local a, buyout = auctionOf(auctionID)
			local lines = {}
			if a then
				if a.bid then lines[#lines + 1] = { text = "High bid", value = money(a.bid) } end
				if a.bidder and a.bidder == UnitGUID("player") then lines[#lines + 1] = { text = "Yours", kind = "good" } end
				lines[#lines + 1] = { text = "Least bid", value = money(a.minBid or 0) }
				if buyout then lines[#lines + 1] = { text = "Buyout", value = money(buyout) } end
				local band = a.left and _G["AUCTION_TIME_LEFT" .. (a.left + 1)]
				if band then lines[#lines + 1] = { text = "Left", value = band } end
			end
			local no = refused()
			if no then lines[#lines + 1] = { text = no, kind = "bad" } end
			t:Lines(lines)
		end
		bidPlaces[auctionID] = bp
		return bp
	end
	local BID = { words = "Bid", fn = function(it) X.tool:Push(bidPlace(it.listing.auctionID)) end }
	-- what a listing's row says beside its price: what differs between the rows of one item (the page
	-- names the item, and a version's level its version): how many alike, its seller when the house
	-- gives one
	local function differs(r)
		local words = {}
		if (r.units or 1) > 1 then words[1] = "x" .. WC.Style.Count(r.units) end
		if r.owner then words[#words + 1] = (r.owners or 1) > 1 and ("%s +%d"):format(r.owner, r.owners - 1) or r.owner end
		return words[1] and table.concat(words, "  ") or nil
	end
	-- An item sold a listing at a time: its listings, each its own row (version: a gear version's bonuses,
	-- its listings alone; nil every one; gone: the auctions bought since the page opened, in no row):
	-- those with a buyout, then those with bids alone; with no look, the read's prices for it
	local function listingRows(l, scan, version, mine, gone)
		local function ours(link) return version == nil or (link and Mk().Version(link) or "") == version end
		local rows = {}
		for i, r in ipairs(l and l.rows or {}) do
			if ours(r.link) and not gone[r.auctionID] then
				local band = r.left and _G["AUCTION_TIME_LEFT" .. (r.left + 1)]
				local row = { key = "listing:" .. (r.auctionID or i), name = money(r.each), detail = differs(r), inline = true,
					tip = r.link or "item:" .. id, right = r.mine and "yours" or band, listing = r }
				if mine and mine.auctionID == r.auctionID then
					row.right = "Buying"
					row.wait = true
				elseif r.auctionID then
					row.press = { words = "Buy", secure = true, hold = WC.HOLD, expect = r.each, ready = T().Ready,
						fn = function() T().BuyListing(r.auctionID, r.each, id) end }
					row.cant = r.mine and "Yours" or select(2, T().CanBuy(id, 1, r.each, r.each, r.auctionID))
				end
				-- a listing that also takes bids: triangle is its Bid page
				if (r.minBid or 0) > 0 and r.auctionID and not r.mine and open() then row.more = BID end
				rows[#rows + 1] = row
			end
		end
		-- the auctions with no buyout, each a row: the least the next bid may be, the high bid under it
		local first = true
		for i, b in ipairs(l and l.bids or {}) do
			if ours(b.link) then
				local band = b.left and _G["AUCTION_TIME_LEFT" .. (b.left + 1)]
				local canBid = b.auctionID and open() and not b.mine
				rows[#rows + 1] = { key = "bid:" .. (b.auctionID or i), name = money(b.minBid), detail = differs(b), inline = true,
					tip = b.link or "item:" .. id, right = b.mine and "yours" or band, label = first and "BID ONLY" or nil, bidding = b,
					go = canBid and bidPlace(b.auctionID) or nil, dim = not canBid or nil }
				first = false
			end
		end
		if not l then
			for i, r in ipairs(B.FromScan(scan and scan.items[id], nil, version)) do
				rows[#rows + 1] = { key = "read:" .. i, name = money(r.each), right = WC.Style.Count(r.count), dim = true,
					tip = version and B.VersionLink(id, version) or "item:" .. id }
			end
			local bidOnly = B.BidOnly(scan and scan.items[id])
			if bidOnly > 0 and version == nil then
				rows[#rows + 1] = { key = "bidonly", name = "Bid only", right = WC.Style.Count(bidOnly), dim = true, tip = "item:" .. id }
			end
		end
		return rows
	end
	-- An item's versions now (gear: each its bonuses): from a live look, every listing's and bid's by its
	-- link; away, the read's. { { bonus, count, cheapest } }, cheapest first (bid only last)
	local function versionsOf(l, scan, gone)
		if not l then return B.Versions(scan and scan.items[id]) end
		local by, out = {}, {}
		local function add(link, units, each)
			local bonus = link and Mk().Version(link) or ""
			local v = by[bonus]
			if not v then
				v = { bonus = bonus, count = 0 }
				by[bonus], out[#out + 1] = v, v
			end
			v.count = v.count + (units or 1)
			if each and (not v.cheapest or each < v.cheapest) then v.cheapest = each end
		end
		for _, r in ipairs(l.rows) do if not gone[r.auctionID] then add(r.link, r.units, r.each) end end
		for _, b in ipairs(l.bids or {}) do add(b.link, b.units) end
		table.sort(out, function(a, b) return (a.cheapest or math.huge) < (b.cheapest or math.huge) end)
		return out
	end
	-- A gear item of several versions is a level: a row a version, named ("of the Monkey"), its cheapest
	-- and how many are up; cross is that version's listings (the player, 2026-12-06: price rows with no
	-- version said were "technically works but the UI is trash")
	local versionPlaces = {}
	local function versionPlace(bonus)
		local vp = versionPlaces[bonus]
		if vp then return vp end
		vp = { id = "buy:" .. id .. ":" .. bonus, title = WAIT, head = place.head, leave = place.leave, hidden = place.hidden,
			icon = place.icon, panel = function(tool_, item) return place.panel(tool_, item) end,
			tip = function() return B.VersionLink(id, bonus) end }
		function vp.items()
			vp.square = open() and not looking[id] and refresh or nil
			vp.title = X.VersionName(id, bonus)
			local l, scan = state()
			local pend = T().Pending()
			local got, gone = bought()
			local rows = listingRows(l, scan, bonus, pend and pend.id == id and pend or nil, gone)
			if got then rows[#rows + 1] = { key = "bought", name = "Bought", right = money(got.total), dim = true } end
			return rows
		end
		versionPlaces[bonus] = vp
		return vp
	end
	place.items = function(tool)
		place.square = open() and not looking[id] and refresh or nil
		local l, scan = state()
		place.title = itemName(id) or place.title
		local pend = T().Pending()
		local mine = pend and pend.id == id and pend or nil
		local got, gone = bought()
		-- What the item is never follows the look in hand: a look says it, and with none (away, its
		-- read given nothing) the game does (Trade's Commodity, the purchase path's own question).
		-- Only a known commodity has Quantity and Buy; anything else is listings, the read's prices
		-- while no look is held (a bag's page turned into a commodity's as its held buy was let go,
		-- the look dropped by the purchase and the item guessed from its class, 2026-12-06)
		local commodity
		if l then commodity = l.commodity else commodity = T().Commodity(id) end
		if not commodity then
			local versions = versionsOf(l, scan, gone)
			local rows
			if #versions > 1 then
				rows = {}
				for _, v in ipairs(versions) do
					rows[#rows + 1] = { key = "version:" .. v.bonus, name = X.VersionName(id, v.bonus), detail = ("%s up"):format(WC.Style.Count(v.count)),
						inline = true, right = v.cheapest and money(v.cheapest) or "bid only", tip = B.VersionLink(id, v.bonus), go = versionPlace(v.bonus) }
				end
				local bidOnly = not l and B.BidOnly(scan and scan.items[id]) or 0
				if bidOnly > 0 then
					rows[#rows + 1] = { key = "bidonly", name = "Bid only", right = WC.Style.Count(bidOnly), dim = true, tip = "item:" .. id }
				end
			else
				rows = listingRows(l, scan, nil, mine, gone)
			end
			if got then rows[#rows + 1] = { key = "bought", name = "Bought", right = money(got.total), dim = true, landed = got.at } end
			return rows
		end
		-- a commodity: how many, and the buy
		local rungs = l and B.FromLook(l.rows) or B.FromScan(scan and scan.items[id])
		local last = opts.limit and B.Upto(rungs, opts.limit) or #rungs
		local up = 0
		for i = 1, last do up = up + rungs[i].count end
		n = math.max(1, math.min(n, math.max(1, up)))
		local sel = B.ForUnits(rungs, n, last)
		local _, total = B.Sum(rungs, sel)
		local function set(to)
			if mine and mine.state ~= "sent" then T().CancelPurchase("changed") end
			n = math.max(1, math.min(math.max(1, up), math.floor(to)))
		end
		local function typeIt()
			WC.ToolType(tool, "units", "", function(text)
				local to = tonumber(text)
				if to and to >= 1 then set(to) end
			end, function(row) return row.number end)
		end
		local rows = {}
		rows[1] = { key = "units", name = "Quantity", inline = true, right = ("of %s"):format(WC.Style.Count(up)),
			number = { text = WC.Style.Count(n), onClick = canType() and typeIt or nil,
				onWheel = function(dir)
					set(n + dir)
					tool:Draw()
				end },
			step = function(dir) set(n + dir) end, stepWords = "Fewer / more",
			press = canType() and { words = "Type", fn = typeIt } or nil }
		local buy = { key = "buy", name = "Buy", inline = true, right = up > 0 and money(total) or "none up" }
		local quoted = mine and mine.state == "priced" and mine.n == n and mine.total
		if got then
			buy.right = ("Bought %s   %s"):format(WC.Style.Count(got.units or 1), money(got.total))
			buy.landed = got.at
		elseif mine and mine.state == "sent" then
			buy.right = "Buying"
			buy.wait = true
		elseif quoted then
			-- the house asks more than was shown: its sum, and the seconds it is held
			buy.right = ("%d s   %s"):format(C_AuctionHouse.GetQuoteDurationRemaining(), money(quoted))
		elseif mine then
			buy.right = "Asking"
		end
		-- the press, while one may buy now: never with none up, nor at the house before its listings
		-- are read; else the purchase path's own question
		if not got then
			buy.press = { words = "Buy", secure = true, hold = WC.HOLD, fn = function() T().Buy(id, n, opts.limit, nil, true, total) end }
			buy.cant = up == 0 and "None up" or (open() and not l) and (T().FailedItem(id) and "No answer" or "Reading")
				or select(2, T().CanBuy(id, n, quoted or total, opts.limit))
		end
		rows[2] = buy
		place.rungs, place.reach = rungs, sel and sel.r or 0
		return rows
	end
	place.panel = function(tool, item)
		live(id)
		local lines, reads = {}, {}
		for _, r in ipairs(Mk().Series(house(), id)) do reads[#reads + 1] = { t = r.taken, low = r.low > 0 and r.low or nil, gone = r.gone } end
		tool:ShowChart(#reads > 0)
		if item and item.listing then
			-- a listing: its price on the chart, and what is its own
			local r = item.listing
			if #reads > 0 then
				tool.chart:Plot(reads, r.each, nil, 14 * 86400, time(), false)
			end
			if isGear(id) then
				local diffs, worn = against(r.link)
				if worn and #diffs > 0 then lines[#lines + 1] = { text = table.concat(diffs, ", ") } end
			end
			if r.bid then lines[#lines + 1] = { text = "Bid", value = money(r.bid) } end
		else
			-- the ladder, the rungs the quantity reaches lit
			local rungs, reach = place.rungs or {}, place.reach or 0
			if #reads > 0 then
				tool.chart:Plot(reads, rungs[reach] and rungs[reach].each or nil, nil, 14 * 86400, time(), false)
			end
			-- six rungs, or as many as the quantity reaches; in a panel with fewer lines than that
			-- (two kept for the house's words under them) the far ones are one line, counted
			local most = 1
			local wanted = math.min(#rungs, math.max(6, reach))
			local shown = math.min(wanted, math.max(1, tool:LinesFit() - 2))
			if shown < wanted then shown = math.max(1, shown - 1) end
			for i = 1, shown do most = math.max(most, rungs[i].count) end
			for i = 1, shown do
				local r = rungs[i]
				lines[#lines + 1] = { text = money(r.each), count = "x" .. WC.Style.Count(r.count), bar = r.count / most,
					lit = i <= reach, mark = r.mine and MINE or (i <= reach and BRONZE or nil) }
			end
			if shown < wanted then lines[#lines + 1] = { text = ("%d more prices"):format(wanted - shown), kind = "dim" } end
		end
		local no = refused()
		if no then lines[#lines + 1] = { text = no, kind = "bad" } end
		-- why the house was not read (its versions not asked, no answer), as the reads say it
		local failed = open() and not T().FreshItem(id, 60) and T().FailedItem(id)
		if failed then lines[#lines + 1] = { text = failed.why, kind = "bad" } end
		tool:Lines(lines)
	end
	return place
end

X.offered, X.wanted = offered, wanted -- the Counter's Buy door says them beside it
-- The Buy front ------------------------------------------------------------------------------------
X.front = { id = "buying", title = "Buy", layout = "full", empty = "never read",
	head = function() return money(GetMoney()), readAge() end, progress = progress,
	clear = function(tool)
		if X.query == "" then return end
		return { words = "Clear", fn = function()
			X.query = ""
			tool:Draw()
		end }
	end,
	icon = function() return [[Interface\Icons\INV_Misc_Bag_10]] end }
function X.front.items(tool)
	X.tool = tool
	startCatalogue()
	local out = {}
	-- the front with words is the same list while its matches, words and field are (a draw for each
	-- cursor move then lays nothing again: Style.List keeps a list it was given before)
	local said = ("%s|%d|%s"):format(X.query, cat.waiting, tostring(canType()))
	if X.query ~= "" and not X.Reading() then
		local found = matches()
		if X.found and X.found.rows == found and X.found.said == said then return X.found.out end
	end
	-- the names the game has still to send, what Find cannot match yet, said on the field
	out[#out + 1] = { key = "find", name = X.query ~= "" and X.query or "Search", hint = X.query == "", field = "search",
		right = cat.waiting > 0 and ("%s unnamed"):format(WC.Style.Count(cat.waiting)) or nil,
		press = canType() and { words = "Search", fn = function() focus(tool) end } or nil }
	if X.query ~= "" then
		if X.Reading() then return out end
		local found = matches()
		-- the rows are shared with the lists: the first carries the count's label on a row of its own
		-- standing for it
		for i, row in ipairs(found) do
			out[#out + 1] = i == 1 and setmetatable({ label = ("%s FOUND"):format(WC.Style.Count(#found)) }, { __index = row }) or row
		end
		X.found = { rows = found, said = said, out = out }
		return out
	end
	for _, run in ipairs(offered()) do
		for i, o in ipairs(run.rows) do
			out[#out + 1] = { key = ("offer:%s:%d"):format(run.label, o.id), name = itemName(o.id) or WAIT,
				detail = o.limit and ("up to %d at %s"):format(o.units, money(o.limit)) or ("up to %d"):format(o.units),
				icon = itemIcon(o.id), tip = "item:" .. o.id, go = X.BuyPlace(o.id, { units = o.units, limit = o.limit }),
				label = i == 1 and run.label or nil }
		end
	end
	for i, w in ipairs(wanted()) do
		out[#out + 1] = { key = "want:" .. w.id, name = itemName(w.id) or WAIT, detail = ("%d still wanted, for %s"):format(w.units, w.text),
			icon = itemIcon(w.id), tip = "item:" .. w.id, go = X.BuyPlace(w.id, { units = w.units }), label = i == 1 and "WANTED" or nil }
	end
	local r = recent()
	for i = 1, math.min(5, #r) do
		out[#out + 1] = { key = "recent:" .. r[i], name = itemName(r[i]) or WAIT, icon = itemIcon(r[i]),
			tip = "item:" .. r[i], go = X.BuyPlace(r[i]), label = i == 1 and "RECENT" or nil }
	end
	if #r > 5 then out[#out + 1] = { key = "recent:all", name = ("All %d recent"):format(#r), go = recentPlace } end
	-- the house's doors, each with an icon so every name starts on one edge
	out[#out + 1] = { key = "shelves", name = "Shelves", go = shelvesPlace, label = "THE HOUSE",
		icon = [[Interface\Icons\INV_Misc_Bag_10]] }
	out[#out + 1] = { key = "under", name = "Under usual", go = underPlace,
		icon = [[Interface\Icons\INV_Misc_Coin_02]] }
	out[#out + 1] = { key = "sold", name = "Most sold", go = soldPlace,
		icon = [[Interface\Icons\INV_Scroll_03]] }
	-- what was bought this visit: rows as the rest are, each the door to its item
	local got = boughtThisVisit()
	for i = 1, math.min(8, #got) do
		local t = got[i]
		out[#out + 1] = { key = "bought:" .. i, name = ("%s x%d"):format(itemName(t.id) or WAIT, t.units or 1), right = money(t.total),
			icon = itemIcon(t.id), tip = "item:" .. t.id, go = X.BuyPlace(t.id), label = i == 1 and "BOUGHT THIS VISIT" or nil }
	end
	return out
end
-- a new read: the catalogue made again (the page in view is drawn again by the tab's own messages,
-- AuctionCounter.lua)
local M = WC.Module("AuctionBuying")
M:On("MARKET_SCAN", function() startCatalogue() end)
M:On("AH_BROWSED", joinBrowsed)
