-- Trading at the auction house (docs/proposals/ah-trading.md): one buy, one post,
-- the player's listings and their cancel, one mail collect, and one record of
-- what happened. Starting a purchase, posting, bidding and cancelling need the
-- player's press; confirming a quoted commodity price, asking for the listings
-- and taking mail work from code (measured 2026-11-29). Every notice is the
-- house's answer, never the request.
--
-- WowCompanionMarketDB.trades["First Last"], forward only, each { at, ev, house, ... }:
--   bought    id, units, total, commodity
--   buy       buy (its number), step, id, units, ...: each step of one purchase (PurchaseModel.lua): asked
--             (limit), quoted (total), sent (total, auction), and how it ended: bought, failed,
--             unavailable, refused, cancelled (why), expired (the quote's time ran out), closed
--   post      post (its number), step, id, ...: each step of one post (PostModel.lua): sent (units,
--             each, length, deposit, commodity, cheapest and cheapestUnits: the cheapest other
--             listing in the look of lookAt), pressed (a press while it was outstanding),
--             event (the house's events and the throttle's while it is outstanding), confirmed,
--             and how it ended: created, failed or closed
--   posted    post, auction, id, name, units, each, length (1..3), deposit (asked before posting)
--   cancelled auction, id, units, total (the listing's, as the house gives it), cost
--   expired   auction, id, units
--   sold      auction, id, units, total (the listing's, as the house gives it)
--   collected kind (an invoice's: buyer, seller; returned; taken for an errand), id, count, money, name
--             (a seller's invoice is the sale: money after the cut, with the deposit back; a
--             commodity listing sold out may never show as `sold`, measured 2026-11-30)
--   plan, revise, close: the fund's positions (Ledger.lua)
--
-- The fund (WC.Trade.Fund(name), the character the player trades with) plans each
-- position before buying it, and its buys must fit an open plan; nothing else is held to
-- a plan, and no sale, post, cancel or vendor is ever refused for one:
--   WC.Trade.Plan{ id=, units=, limit=, target=, hours= (or sellBy=), giveUp=, expect=, why=, tests= }
--   WC.Trade.Revise(pos, { target=, ..., why= })   WC.Trade.Close(pos, why)
--   WC.Trade.Ledger(who)                           each position: plan, revisions, what happened
--
-- Presses (agents offer them; the record is read with WC.Trade.Text(n, who)):
--   WCAHBuy(itemID, units, limit)  a commodity at most `limit` each: one press,
--     the house's price confirmed only when within it; with no limit the first
--     press shows the price and the second buys at it. Anything else: units 1,
--     its cheapest buyout (refused over the limit), the second press buys.
--   WCAHPrice(itemID, units, limit, expect) the Auction tab's Buy page (AuctionBuying.lua): the
--     press asks the house's price for that many and buys when it is no more than expect, the sum
--     the page showed; a dearer quote is held, and the next press buys at it (a limit refuses a
--     quote over it; with no expect nothing is confirmed by itself). WC.Trade.Pending() is the purchase
--     open (its total once quoted); the bus says AH_BUY at each change
--   WCAHBuyListing(auctionID, buyout, itemID)  one listing at its buyout (the Buy page's second
--     press, after Take); the house's refusal is WC.Trade.Refusal()
--   WCAHBuyEach({id, ...})         one of each not owned (held anywhere, or bought
--     since this character's mail was last seen), a WCAHBuy press at a time
--   WCAHPost(item, units, each, length)   the one way to post (PostModel.lua): one post
--     from the bags, sent once and outstanding until the house answers or closes; the
--     price against the cheapest other listing is said with it (with no look under 3
--     minutes old, the first press looks and the second posts); a warning from the
--     house waits for the same press again
--     (a fifth argument, true: quiet, for a page that shows the post's states itself, WC.Trade.Posting)
--   WC.Trade.Look(itemID, fn)      the house's listings of one item now (no press)
--   WC.Trade.Looks({ids}, fn)      several, one text when all have answered
--   WCAHCancel(auctionID)          one of the player's listings
--   WCMailCollect()                at a mailbox: every auction invoice's money and
--     items, and the items of this character's cancelled or expired posts

local T = {}
WC.Trade = T

local house, mailOpen
local cancel   -- { auction, id, units, total, cost, at } until the house answers
local commodity = {} -- itemID -> whether the house sells it by quantity
local skipped = {}   -- itemID -> true: not listed or failed this visit (BuyEach)
local listed = {}    -- auctionID -> { id, buyout } seen in a search this visit
local owned = {}     -- the player's listings as the house last sent them
local function ask() if house then C_AuctionHouse.QueryOwnedAuctions({}) end end

local function name(id) return select(2, C_Item.GetItemInfo(id)) or ("item " .. id) end
local function money(c) return GetMoneyString(math.max(0, math.floor(c or 0)), true) end
local function me()
	local first, last = UnitName("player")
	return last and last ~= "" and (first .. " " .. last) or first
end
local function trades(who)
	local db = WowCompanionMarketDB
	db.trades = db.trades or {}
	who = who or me()
	db.trades[who] = db.trades[who] or {}
	return db.trades[who]
end
local function note(ev, t)
	t.ev, t.at, t.house = ev, time(), house
	table.insert(trades(), t)
	return t
end
local function find(ev, auction)
	for _, t in ipairs(trades()) do
		if t.ev == ev and t.auction == auction then return t end
	end
end

-- The fund's plans ------------------------------------------------------------

local Ledger = WC.TradeLedger

-- the character the player trades with ("First Last"); with a name, sets it
function T.Fund(who)
	if who then WowCompanionMarketDB.fund = who end
	return WowCompanionMarketDB.fund
end

local function need(t, key, kind)
	local v = t[key]
	if kind == "number" and not (type(v) == "number" and v >= 0) then return key .. " (copper or units, a number)" end
	if kind == "string" and not (type(v) == "string" and v ~= "") then return key .. " (words)" end
end

-- a position for the character logged in: returns what the record now says of it, or why not
function T.Plan(p)
	local missing = {}
	for _, k in ipairs({ "id", "units", "limit", "target", "giveUp" }) do missing[#missing + 1] = need(p, k, "number") end
	for _, k in ipairs({ "expect", "why" }) do missing[#missing + 1] = need(p, k, "string") end
	local sellBy = p.sellBy or (type(p.hours) == "number" and time() + p.hours * 3600)
	if not sellBy then missing[#missing + 1] = "hours (or sellBy, a time)" end
	if #missing > 0 then return "Not planned: it needs " .. table.concat(missing, ", ") .. "." end
	local list = trades()
	local open = Ledger.Open(list, p.id)
	if open then return ("Not planned: position %d holds %s open; revise or close it."):format(open.pos, name(p.id)) end
	local pos = Ledger.Next(list)
	note("plan", { pos = pos, id = p.id, units = p.units, limit = p.limit, target = p.target, sellBy = sellBy,
		giveUp = p.giveUp, expect = p.expect, why = p.why, tests = type(p.tests) == "string" and p.tests or nil })
	return T.Ledger(nil, 0)
end

local REVISABLE = { units = "number", limit = "number", target = "number", sellBy = "number", giveUp = "number", expect = "string",
	tests = "string" }

-- changes to an open position's plan, with why: its earlier plan stays in the record
function T.Revise(pos, changes)
	if type(changes) ~= "table" or not (type(changes.why) == "string" and changes.why ~= "") then
		return "Not revised: say why."
	end
	local list = trades()
	local found
	for _, p in ipairs(Ledger.Positions(list)) do if p.pos == pos then found = p end end
	if not found or found.closed then return ("Not revised: no open position %s."):format(tostring(pos)) end
	local t = { pos = pos, why = changes.why }
	if type(changes.hours) == "number" then t.sellBy = time() + changes.hours * 3600 end
	for k, kind in pairs(REVISABLE) do
		if changes[k] ~= nil then
			if type(changes[k]) ~= kind then return ("Not revised: %s is a %s."):format(k, kind) end
			t[k] = changes[k]
		end
	end
	note("revise", t)
	return T.Ledger(nil, 0)
end

function T.Close(pos, why)
	if not (type(why) == "string" and why ~= "") then return "Not closed: say why." end
	local open
	for _, p in ipairs(Ledger.Positions(trades())) do if p.pos == pos and not p.closed then open = p end end
	if not open then return ("Not closed: no open position %s."):format(tostring(pos)) end
	note("close", { pos = pos, why = why })
	return T.Ledger(nil, 0)
end

-- `who`'s positions as text (nil: the character logged in), with the newest `closed`
-- closed ones (default 5)
function T.Ledger(who, closed)
	who = who or me()
	local list = (WowCompanionMarketDB.trades or {})[who] or {}
	local home = WC.Market.Home()
	local cut = WC.Market.Cut(home)
	local scan = WC.Market.Latest(home)
	-- gold: live when it is the one logged in, else as that character last had it
	-- (WowCompanionMarketDB.gold, kept below)
	local gold = who == me() and GetMoney() or (WowCompanionMarketDB.gold or {})[who]
	return Ledger.Text(list, { name = name, money = money, now = time(), cut = cut, closed = closed, gold = gold,
		scanAt = scan and scan.taken })
end

-- Buying -------------------------------------------------------------------

local function bought(id, units, total, isCommodity)
	note("bought", { id = id, units = units, total = total, commodity = isCommodity })
	WC.Send("AH_BOUGHT", id, units)
end

-- The one purchase path (PurchaseModel.lua): one purchase open at a time, every step in the record
local purchase = WC.PurchaseModel.New({
	ah = C_AuctionHouse, clock = GetTime, gold = GetMoney, name = name, coins = money,
	note = function(ev, t)
		local r = note(ev, t)
		if ev == "bought" then
			T.Stale(t.id)
			WC.Send("AH_BOUGHT", t.id, t.units)
		end
		return r
	end,
	say = function(text) WC.Say(text) end,
	send = WC.Send,
	fits = function(id, units, limit)
		if T.Fund() ~= me() then return true end
		return Ledger.Fits(trades(), id, units, limit)
	end,
	search = function(id)
		C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(id),
			{ { sortOrder = Enum.AuctionHouseSortOrder.Buyout, reverseSort = false } }, false)
	end,
	after = function(s_, fn) C_Timer.After(s_, fn) end,
})

-- "First Last", the character logged in, as the record keys them; and a character's record, read
-- only (nil: the one logged in): the other addons read the record through these, never the save
function T.Me() return me() end
function T.Record(who) return trades(who) end

-- the purchase open: { id, n, limit, total (once priced), auctionID (a listing), state, at }
function T.Pending() return purchase.Pending() end
-- the house's last refusal of a purchase: { auctionID, id, err, at }
function T.Refusal() return purchase.Refusal() end
-- the price the house quoted for this many, while the next press would buy them
function T.Quote(itemID, units) return purchase.Quote(itemID, units) end
-- let the purchase go (the Buy page left, circle): a held quote is cancelled at the house
function T.CancelPurchase(why) purchase.Cancel(why) end

-- onDone(ok) when the house answers: true bought, false not, nil the house closed or it was let
-- go. hold: the quote waits for the next press even under the limit (the Buy page's two presses).
-- Returns true when something was sent.
function T.Buy(itemID, units, limit, onDone, hold, expect)
	if not house then return WC.Say("Open the auction house first.") end
	return purchase.Buy(itemID, units, limit, onDone, hold, expect)
end

-- One of each not owned, a press at a time: a press prices the next missing one,
-- the next buys it; one not listed, or failed, is passed over until the house closes.
-- Owned: in this character's bags or bank, or bought since its mailbox was last open
-- (a purchase waits in the mail).
local function owns(id)
	if C_Item.GetItemCount(id, true) > 0 then return true end
	local mailAt = (WowCompanionMarketDB.mailAt or {})[me()] or 0
	for _, t in ipairs(trades()) do
		if t.ev == "bought" and t.id == id and t.at >= mailAt then return true end
	end
	return false
end
-- one listing at its buyout (its auction ID from a look this visit): a press; the answer is
-- AUCTION_HOUSE_PURCHASE_COMPLETED, or the house's refusal (T.Refusal)
function T.BuyListing(auctionID, buyout, itemID)
	if not house then return WC.Say("Open the auction house first.") end
	listed[auctionID] = nil -- ours: recorded by the purchase, not as a listing bought elsewhere
	return purchase.BuyListing(auctionID, buyout, itemID)
end

function T.BuyEach(ids)
	local b = purchase.Pending()
	if b and b.total and b.n == 1 and tContains(ids, b.id) then return T.Buy(b.id, 1) end
	for _, id in ipairs(ids) do
		if not skipped[id] and not owns(id) then return T.Buy(id, 1, nil, function(ok) if not ok then skipped[id] = true end end) end
	end
	WC.Say("Nothing left to buy: you have one of each, or the rest are not listed.")
end

local function onBuyEvent(event, a, b)
	if event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED" then
		local key = a
		for i = 1, C_AuctionHouse.GetNumItemSearchResults(key) do
			local r = C_AuctionHouse.GetItemSearchResultInfo(key, i)
			if r and r.buyoutAmount then listed[r.auctionID] = { id = key.itemID, buyout = r.buyoutAmount } end
		end
	end
	local ours = purchase.Event(event, a, b)
	if event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
		-- a listing seen this visit bought by Blizzard's window (ours is the purchase's own record)
		local l = listed[a]
		listed[a] = nil
		if l and not ours then bought(l.id, 1, l.buyout, false) end
	end
end
local tick = CreateFrame("Frame")
local since = 0
tick:SetScript("OnUpdate", function(_, dt)
	since = since + dt
	if since < 1 then return end
	since = 0
	purchase.Tick()
end)

-- Looking one item up ---------------------------------------------------------

-- T.Look(itemID, onDone): the house's listings of one item now, by one search
-- (no press needed: SendSearchQuery is not a hardware call). onDone(text, look)
-- when it answers, or with why not (the house closed, no answer in 5 s).
-- look = { id, house, at, commodity, total (units listed), full (every row the house has was
-- read), rows = { { each, units, mine, owner (a seller's name, when the house gives one), owners
-- (how many sellers) } ... } cheapest first }, kept in WowCompanionMarketDB.looks[house][id]
-- so a post can check against it (T.Fresh). An agent reads it through the strip:
--   WC.Trade.Look(13760, function(t) WowCompanion_Strip.Send(t, 8) end)
local looking = {} -- itemID -> { onDone = { fn, ... }, at, got (batches read) } while a search is out
local LOOK_ROWS = 15
-- A search answers with its first rows; the rest are asked for (RequestMore...) as each batch
-- arrives, MORE batches at most (each is a message to the house, and a deep ladder has hundreds):
-- a look that stopped short says so (look.full false, look.total every unit the house lists).
-- A batch that does not come in STALL seconds ends the look with what was read.
local MORE, STALL = 6, 3

local function looks()
	local db = WowCompanionMarketDB
	db.looks = db.looks or {}
	db.looks[house] = db.looks[house] or {}
	return db.looks[house]
end

function T.LookText(l)
	local rows = {}
	for i = 1, math.min(#l.rows, LOOK_ROWS) do
		local r = l.rows[i]
		rows[i] = ("%d x%d%s"):format(r.each, r.units, r.mine and " (ours)" or "")
	end
	return ("LOOK %s %s %d (%s) %s: %d listed, %s; cheapest first: %s"):format(l.house, date("%m-%d %H:%M:%S", l.at),
		l.id, name(l.id), l.commodity and "by quantity" or "single listings", l.total, #l.rows .. " prices",
		#rows > 0 and table.concat(rows, ", ") or "none listed")
end

local function endLook(id, text, l)
	local w = looking[id]
	looking[id] = nil
	if not w then return end
	for _, fn in ipairs(w.onDone) do
		local ok, err = pcall(fn, text, l)
		if not ok then geterrorhandler()(err) end
	end
end

function T.Look(itemID, onDone)
	onDone = onDone or function(text) WC.Say(text) end
	if not house then return onDone("LOOK closed: open the auction house first.") end
	if looking[itemID] then return table.insert(looking[itemID].onDone, onDone) end
	local w = { onDone = { onDone }, at = GetTime() }
	looking[itemID] = w
	-- unanswered in 5 s, it asks once more before saying so
	local function ask(try)
		C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(itemID),
			{ { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }, true)
		C_Timer.After(5, function()
			if looking[itemID] ~= w or w.got or not house then return end
			if try < 2 then return ask(try + 1) end
			endLook(itemID, ("LOOK %d: the house did not answer twice in 5 s (throttled?); ask again."):format(itemID))
		end)
	end
	ask(1)
end

-- several items: onDone(text) once, when every look has answered, one line each in
-- the order asked (one strip for them all). One search at a time, each sent when the
-- one before answered: searches sent in one frame lost an answer, which then waited
-- the 5 s retry (measured 2026-12-01: three items took 5 s every round).
function T.Looks(ids, onDone)
	onDone = onDone or function(text) WC.Say(text) end
	local texts = {}
	local function from(i)
		if i > #ids then return onDone(table.concat(texts, "\n")) end
		T.Look(ids[i], function(text)
			texts[i] = text
			from(i + 1)
		end)
	end
	from(1)
end

-- Asking the house what it lists ------------------------------------------------
-- T.Browse(query): the house asked for every item it lists that query answers (Blizzard's own browse:
-- query = { words, class, sub }, words a name's, class and sub Blizzard's item class and subclass),
-- its rows read into what was browsed this visit, the rest of them asked for as each batch lands,
-- until the house says it has sent all. One browse at a time, the newest kept waiting while one is
-- out, and each sent only when the house's message throttle is ready: a query the house left
-- unanswered held that throttle, every press at the house refused, until the game was quit (two
-- browses sent from agent code; addon code's was answered in 0.13 s: the auction plan's 8.7). T.Browsed() -> { [itemID] = { up (units listed, every version), low (the cheapest each),
-- at } } this visit; the bus says AH_BROWSED as each batch lands.
local browsed, browsing, browseNext = {}, nil, nil
local function readBrowse()
	local by = {}
	for _, r in ipairs(C_AuctionHouse.GetBrowseResults() or {}) do
		local id = r.itemKey and r.itemKey.itemID
		if id then
			local b = by[id] or { up = 0, at = time() }
			by[id] = b
			b.up = b.up + (r.totalQuantity or 0)
			if r.minPrice and r.minPrice > 0 and (not b.low or r.minPrice < b.low) then b.low = r.minPrice end
		end
	end
	for id, b in pairs(by) do browsed[id] = b end
	WC.Send("AH_BROWSED")
end
local function sendBrowse()
	if browsing or not browseNext or not house or not C_AuctionHouse.IsThrottledMessageSystemReady() then return end
	local q = browseNext
	browseNext, browsing = nil, q
	local order = Enum.AuctionHouseSortOrder
	C_AuctionHouse.SendBrowseQuery({ searchString = q.words or "",
		sorts = { { sortOrder = order.Price, reverseSort = false }, { sortOrder = order.Name, reverseSort = false } },
		filters = {}, itemClassFilters = q.class and { { classID = q.class, subClassID = q.sub } } or {} })
end
function T.Browse(query)
	if not house then return end
	browseNext = query
	sendBrowse()
end
function T.Browsed() return house and browsed or {} end
function T.Browsing() return browsing ~= nil or browseNext ~= nil end
local browser = CreateFrame("Frame")
for _, e in ipairs({ "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", "AUCTION_HOUSE_BROWSE_FAILURE",
	"AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_CLOSED", "AUCTION_HOUSE_SHOW" }) do
	browser:RegisterEvent(e)
end
browser:SetScript("OnEvent", function(_, event)
	if event == "AUCTION_HOUSE_SHOW" or event == "AUCTION_HOUSE_CLOSED" then
		wipe(browsed)
		browsing, browseNext = nil, nil
		return
	end
	if event == "AUCTION_HOUSE_BROWSE_FAILURE" then
		browsing = nil
	elseif event ~= "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" and browsing then
		readBrowse()
		if C_AuctionHouse.HasFullBrowseResults() then browsing = nil else browsing.more = true end
	end
	-- the rest of an answer, or the browse waiting, once the house takes messages again
	if C_AuctionHouse.IsThrottledMessageSystemReady() then
		if browsing and browsing.more then
			browsing.more = nil
			C_AuctionHouse.RequestMoreBrowseResults()
		else
			sendBrowse()
		end
	end
end)

-- a look is no longer what the house holds once a purchase, post or cancel of ours changed it: it
-- is dropped, and the page showing it asks again (a bought listing stood on the Buy page for a
-- minute, and a second press on it was answered "gone", 2026-12-05)
function T.Stale(itemID)
	if house then looks()[itemID] = nil end
end

-- the newest look at this house within `seconds` (default 180)
function T.Fresh(itemID, seconds)
	if not house then return end
	local l = looks()[itemID]
	if l and time() - l.at <= (seconds or 180) then return l end
end

local function onLookEvent(event, a)
	local id, l, key
	if event == "COMMODITY_SEARCH_RESULTS_UPDATED" or event == "COMMODITY_SEARCH_RESULTS_ADDED" then
		id = a
		if not looking[id] then return end
		l = { id = id, house = house, at = time(), commodity = true, rows = {},
			total = C_AuctionHouse.GetCommoditySearchResultsQuantity(id) or 0 }
		for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(id) do
			local r = C_AuctionHouse.GetCommoditySearchResultInfo(id, i)
			if r and r.unitPrice then
				local last = l.rows[#l.rows]
				local mine = (r.numOwnerItems or 0) > 0 or r.containsOwnerItem or false
				if last and last.each == r.unitPrice and last.mine == mine then last.units = last.units + r.quantity
				else l.rows[#l.rows + 1] = { each = r.unitPrice, units = r.quantity, mine = mine,
					owner = r.owners and r.owners[1], owners = r.totalNumberOfOwners } end
			end
		end
		l.full = C_AuctionHouse.HasFullCommoditySearchResults(id)
	elseif event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED" then
		id, key = a and a.itemID, a
		if not id or not looking[id] then return end
		l = { id = id, house = house, at = time(), commodity = false, rows = {},
			total = C_AuctionHouse.GetItemSearchResultsQuantity(a) or 0 }
		for i = 1, C_AuctionHouse.GetNumItemSearchResults(a) do
			local r = C_AuctionHouse.GetItemSearchResultInfo(a, i)
			if r and r.buyoutAmount and (r.quantity or 0) > 0 then
				-- one row is a group of like auctions: buyoutAmount is one auction's price and
				-- quantity how many there are (measured 12-02: 3 at 2g19s18c read 21918 / 3)
				l.rows[#l.rows + 1] = { each = r.buyoutAmount, units = r.quantity,
					mine = r.containsOwnerItem or false, auctionID = r.auctionID, link = r.itemLink,
					left = r.timeLeft, bid = r.bidAmount, minBid = r.minBid,
					owner = r.owners and r.owners[1], owners = r.totalNumberOfOwners }
				if r.auctionID then listed[r.auctionID] = { id = id, buyout = r.buyoutAmount } end
			end
		end
		table.sort(l.rows, function(x, y) return x.each < y.each end)
		l.full = C_AuctionHouse.HasFullItemSearchResults(a)
	else
		return
	end
	looks()[id] = l
	-- more of it at the house: asked for, the look ending when it is all read, at MORE batches, or
	-- when a batch does not come
	local w = looking[id]
	w.got = (w.got or 0) + 1
	if not l.full and w.got < MORE then
		local batch = w.got
		if l.commodity then C_AuctionHouse.RequestMoreCommoditySearchResults(id)
		else C_AuctionHouse.RequestMoreItemSearchResults(key) end
		C_Timer.After(STALL, function()
			if looking[id] == w and w.got == batch then endLook(id, T.LookText(l), l) end
		end)
		return
	end
	endLook(id, T.LookText(l), l)
end

-- Posting ------------------------------------------------------------------

-- The game's names of the three lengths, shortest first (a post's `length` is the index)
function T.Lengths() return { AUCTION_DURATION_ONE, AUCTION_DURATION_TWO, AUCTION_DURATION_THREE } end

-- The one post path (PostModel.lua); WCAHPost, a press, is its one way in
local function inBags(item)
	for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and (info.itemID == item or info.hyperlink == item) then
				return ItemLocation:CreateFromBagAndSlot(bag, slot), info
			end
		end
	end
end
local posting = WC.PostModel.New({
	ah = C_AuctionHouse, status = Enum.ItemCommodityStatus, find = inBags, coins = money, now = time,
	open = function() return house ~= nil end,
	gold = GetMoney,
	note = function(ev, t)
		if ev == "posted" then T.Stale(t.id) end
		return note(ev, t)
	end,
	serial = function() return #trades() + 1 end,
	fresh = function(id) return T.Fresh(id) end,
	look = function(id, fn) T.Look(id, fn) end,
	say = function(text) WC.Say(text) end,
	send = WC.Send,
	owned = function() ask() end,
	lengths = T.Lengths,
	warning = function() return ((CONFIRM_AUCTION_POSTING_TEXT or ""):gsub("|n", " ")) end,
	error = function() return ((AUCTION_POSTING_ERROR_TEXT or ""):gsub("|n", " ")) end,
})

-- The listings, and their cancel -------------------------------------------

-- the player's listings as the house last sent them (asked as it opens and after
-- each post and cancel): { auction, id, link, units, total, each, status ("active" or
-- "sold"), left (seconds) }. The house's buyoutAmount here is a unit's price while the listing is
-- active (8 Smallfish posted at 89c each read 89, 2026-12-05) and the sale's total once sold (a sold row
-- of 28 Mageweave read 11172, 3s 99c each, 2026-11-30).
function T.Listings() return owned end

local function onOwned()
	wipe(owned)
	for i = 1, C_AuctionHouse.GetNumOwnedAuctions() do
		local a = C_AuctionHouse.GetOwnedAuctionInfo(i)
		if a then
			local sold = a.status == Enum.AuctionStatus.Sold
			local n, raw = math.max(1, a.quantity or 1), a.buyoutAmount or 0
			local each = sold and math.floor(raw / n) or raw
			local total = sold and raw or raw * n
			owned[#owned + 1] = { auction = a.auctionID, id = a.itemKey.itemID, link = a.itemLink, units = a.quantity,
				total = total, each = each, status = sold and "sold" or "active",
				left = a.timeLeftSeconds }
			if sold and not find("sold", a.auctionID) then
				note("sold", { auction = a.auctionID, id = a.itemKey.itemID, units = a.quantity, total = total })
			end
		end
	end
end

function T.Cancel(auctionID)
	if not house then return WC.Say("Open the auction house first.") end
	if cancel and GetTime() - cancel.at < 5 then return WC.Say("Still cancelling the last one.") end
	local a
	for _, x in ipairs(owned) do if x.auction == auctionID then a = x end end
	if not a then return WC.Say(("No listing %s of yours: read the listings again."):format(tostring(auctionID))) end
	if not C_AuctionHouse.CanCancelAuction(auctionID) then return WC.Say(("%s cannot be cancelled."):format(a.link or name(a.id))) end
	cancel = { auction = auctionID, id = a.id, link = a.link, units = a.units, total = a.total,
		cost = C_AuctionHouse.GetCancelCost(auctionID), at = GetTime() }
	C_AuctionHouse.CancelAuction(auctionID)
end

-- the event's argument is not the auction (0 in a purchase, 114 for a cancel,
-- measured 2026-11-29): the cancel asked for is the one answered
local function onCancelled()
	local c = cancel
	if not c or purchase.Sending() then return end
	cancel = nil
	note("cancelled", { auction = c.auction, id = c.id, units = c.units, total = c.total, cost = c.cost })
	T.Stale(c.id)
	WC.Say(("Cancelled %s x%d (cost %s; the deposit is lost); it comes back by mail."):format(
		c.link or name(c.id), c.units, money(c.cost)))
	ask()
end

local function onExpired(auctionID)
	local p = find("posted", auctionID)
	if p and not find("expired", auctionID) then note("expired", { auction = auctionID, id = p.id, units = p.units }) end
end

-- Mail ---------------------------------------------------------------------

-- units of each item the house owes this character by mail: bought, or a post
-- cancelled or expired, less what was collected
local function owed()
	local out = {}
	for _, t in ipairs(trades()) do
		if t.ev == "bought" or t.ev == "cancelled" or t.ev == "expired" then out[t.id] = (out[t.id] or 0) + t.units
		elseif t.ev == "collected" and t.id then out[t.id] = (out[t.id] or 0) - t.count end
	end
	return out
end

local collect -- { want = fn(id) or nil, took, wait = fn, since, refreshes, refresh, told, label }
local loop = CreateFrame("Frame")
loop:Hide()

local function finish(why)
	local c = collect
	collect = nil
	loop:Hide()
	WC.Say(("Mail: took %d.%s"):format(c.took, why and (" " .. why) or ""))
	if c.onDone then c.onDone() end
end

local function freeSlots()
	local n = 0
	for bag = 0, NUM_BAG_SLOTS do n = n + (C_Container.GetContainerNumFreeSlots(bag) or 0) end
	return n
end

-- the house's own returns ("Auction expired: %s", "Auction cancelled: %s"): taken whether
-- or not the record saw the post end (an expiry while logged out is never noted, so the
-- record owes nothing for it: 394 Tangy were left in the mail, 2026-12-04)
local returnSubjects = {}
for _, fmt in ipairs({ AUCTION_EXPIRED_MAIL_SUBJECT, AUCTION_REMOVED_MAIL_SUBJECT }) do
	if type(fmt) == "string" then
		local pat = fmt:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
		returnSubjects[#returnSubjects + 1] = "^" .. (pat:gsub("%%s", ".+"))
	end
end
local function isReturn(subject)
	if type(subject) ~= "string" then return false end
	for _, p in ipairs(returnSubjects) do if subject:find(p) then return true end end
	return false
end

-- the next thing to take, and takes it: true when it did
local function takeNext(c)
	local due = not c.want and owed()
	local shown = GetInboxNumItems()
	for i = 1, shown do
		local _, _, _, subject, cash, _, _, items = GetInboxHeaderInfo(i)
		local returned = not c.want and isReturn(subject)
		-- as Blizzard's mail window reads an invoice: its text first
		local kind, itemName, count
		if not c.want and select(5, GetInboxText(i)) then
			kind, itemName, _, _, _, _, _, _, _, _, count = GetInboxInvoiceInfo(i)
		end
		if kind and cash and cash > 0 then
			note("collected", { kind = kind, name = itemName, count = count, money = cash })
			local before = GetMoney()
			TakeInboxMoney(i)
			c.wait = function() return GetMoney() ~= before end
			return true
		end
		for a = 1, items and ATTACHMENTS_MAX_RECEIVE or 0 do
			local _, id, _, n = GetInboxItem(i, a)
			local take
			if c.want then take = id and c.want(id)
			else take = id and (kind == "buyer" or returned or (due[id] or 0) > 0) end
			if take then
				if freeSlots() == 0 then return finish("Your bags are full.") end
				note("collected", { kind = kind or (c.want and "taken" or "returned"), id = id, count = n })
				local before = C_Item.GetItemCount(id)
				TakeInboxItem(i, a)
				c.wait = function() return C_Item.GetItemCount(id) ~= before end
				return true
			end
		end
	end
end

local at = 0
loop:SetScript("OnUpdate", function(_, dt)
	at = at + dt
	if at < 0.25 or not collect then return end
	at = 0
	local c = collect
	if not mailOpen then return finish("The mailbox closed.") end
	if c.wait then
		if c.wait() or GetTime() - c.since > 3 then c.wait = nil end
		return
	end
	c.since = GetTime()
	if takeNext(c) then c.took, c.refreshes = c.took + 1, 0 return end
	if not collect then return end
	-- nothing to take in the shown mails: more past them, once the server lets us ask
	-- (twice found nothing new: what is left is not in the mail)
	local shown, total = GetInboxNumItems()
	if total > shown and c.refreshes < 2 then
		if not c.told then c.told = true WC.Say("Mail: waiting for the server to show the mail past the first 50.") end
		if C_Mail.CanCheckInbox() and GetTime() - (c.refresh or 0) > 5 then
			c.refresh, c.refreshes = GetTime(), c.refreshes + 1
			CheckInbox()
		end
		return
	end
	finish()
end)

-- At a mailbox: want(itemID) -> take that attachment (nil: the auction house's
-- mail, as WCMailCollect says). onDone() when nothing is left to take.
function T.Collect(want, onDone)
	if not mailOpen then return WC.Say("Mail: open a mailbox first.") end
	if collect then return end
	collect = { want = want, onDone = onDone, took = 0, refreshes = 0, since = GetTime() }
	loop:Show()
end

-- whether a mailbox is open
function T.MailOpen() return mailOpen == true end
-- the mailbox as the game shows it now: its mails, in MailModel's shape, and how many the server
-- has not shown yet
local function readInbox()
	local inbox = {}
	local shown, total = GetInboxNumItems()
	for i = 1, shown do
		local _, _, _, subject, cash, _, _, items = GetInboxHeaderInfo(i)
		local m = { returned = isReturn(subject), money = cash, items = {} }
		if select(5, GetInboxText(i)) then
			local kind, itemName, _, _, _, _, _, _, _, _, count = GetInboxInvoiceInfo(i)
			m.invoice, m.name, m.count = kind, itemName, count
		end
		for k = 1, items and ATTACHMENTS_MAX_RECEIVE or 0 do
			local _, id, _, n = GetInboxItem(i, k)
			if id then m.items[#m.items + 1] = { id = id, n = n } end
		end
		inbox[#inbox + 1] = m
	end
	return inbox, math.max(0, (total or shown) - shown)
end
-- each reading of the open mailbox kept, this character's: what is left in it when it closes is
-- the last one (MailModel.Waiting's seen)
local function keepReading()
	local inbox, more = readInbox()
	WowCompanionMarketDB.mailSeen = WowCompanionMarketDB.mailSeen or {}
	WowCompanionMarketDB.mailSeen[me()] = { at = time(), rows = WC.MailModel.Read(inbox).rows, more = more }
end
-- what the mail holds of the house's (MailModel.lua): the mailbox's own while it is open, else
-- its last reading and what the record says came since
function T.Waiting()
	local db = WowCompanionMarketDB
	return WC.MailModel.Waiting(mailOpen and (readInbox()) or nil, trades(), (db.mailSeen or {})[me()], (db.mailAt or {})[me()], WC.House.Pays)
end

-- Reading the record -------------------------------------------------------

-- every character's purchases and cancels at a house between two times, for the
-- market's history: bought[id] = { units (commodities), buyouts = { [buyout] = n } },
-- cancelled[id] = { [each] = units }, each the listing's total over its units
function T.Mine(where, from, to)
	local got, gone = {}, {}
	for _, list in pairs(WowCompanionMarketDB.trades or {}) do
		for _, t in ipairs(list) do
			if t.house == where and t.at > from and t.at <= to then
				if t.ev == "bought" then
					local b = got[t.id] or { units = 0, buyouts = {} }
					got[t.id] = b
					if t.commodity then b.units = b.units + t.units
					else b.buyouts[t.total] = (b.buyouts[t.total] or 0) + 1 end
				elseif t.ev == "cancelled" then
					local c = gone[t.id] or {}
					gone[t.id] = c
					local each = math.floor(t.total / math.max(1, t.units))
					c[each] = (c[each] or 0) + t.units
				end
			end
		end
	end
	return got, gone
end

-- posts of an item at a length, on any character: it expired there at least
-- twice and never sold
function T.Failed(id, length)
	local posts, expired, sold = {}, 0, 0
	for _, list in pairs(WowCompanionMarketDB.trades or {}) do
		for _, t in ipairs(list) do
			if t.ev == "posted" and t.id == id and t.length == length then posts[t.auction] = true end
		end
		for _, t in ipairs(list) do
			if posts[t.auction] then
				if t.ev == "expired" then expired = expired + 1 elseif t.ev == "sold" then sold = sold + 1 end
			end
		end
	end
	return sold == 0 and expired >= 2
end

-- for a strip read: `who`'s record ("First Last"; nil: the character logged in), its
-- newest `n` (default 40); with the gold and listings when it is the one logged in
function T.Text(n, who)
	who = who or me()
	if not (WowCompanionMarketDB.trades or {})[who] then
		local known = {}
		for k in pairs(WowCompanionMarketDB.trades or {}) do known[#known + 1] = k end
		return ("No trade record for %s (records: %s)."):format(who, table.concat(known, ", "))
	end
	local here = who == me()
	local lines = { here and ("%s: %s, house %s"):format(who, money(GetMoney()), house or "closed")
		or ("%s (not logged in: gold and listings unknown here)"):format(who), "== listings ==" }
	for _, a in ipairs(here and owned or {}) do
		lines[#lines + 1] = ("%d %s x%d at %s each, %s%s"):format(a.auction, name(a.id), a.units or 0, money(a.each),
			a.status, a.left and (", " .. math.floor(a.left / 60) .. " min left") or "")
	end
	lines[#lines + 1] = "== record =="
	local list = trades(who)
	for i = math.max(1, #list - (n or 40) + 1), #list do
		local t, parts = list[i], {}
		for k, v in pairs(t) do
			if k ~= "at" and k ~= "ev" then parts[#parts + 1] = k .. "=" .. tostring(v) end
		end
		table.sort(parts)
		lines[#lines + 1] = ("%s %s %s"):format(date("%m-%d %H:%M", t.at), t.ev, table.concat(parts, " "))
	end
	return table.concat(lines, "\n")
end

-- The presses ---------------------------------------------------------------

function WCAHBuy(itemID, units, limit) T.Buy(itemID, units or 1, limit) end
function WCAHBuyEach(ids) T.BuyEach(ids) end
function WCAHPrice(itemID, units, limit, expect) if itemID then T.Buy(itemID, units or 1, limit, nil, true, expect) end end
function WCAHBuyListing(auctionID, buyout, itemID) if auctionID then T.BuyListing(auctionID, buyout, itemID) end end
-- the last post's steps, one line each, from the record (`who`: nil, the character logged in)
function T.PostTrace(who)
	local list, n = trades(who), nil
	for i = #list, 1, -1 do
		if list[i].post then n = list[i].post break end
	end
	if not n then return "no post in the record" end
	local out = {}
	for _, t in ipairs(list) do
		if t.post == n then
			local parts = {}
			for k, v in pairs(t) do
				if k ~= "at" and k ~= "ev" and k ~= "post" and k ~= "house" then parts[#parts + 1] = k .. "=" .. tostring(v) end
			end
			table.sort(parts)
			out[#out + 1] = ("%s %s %s"):format(date("%H:%M:%S", t.at), t.ev, table.concat(parts, " "))
		end
	end
	return table.concat(out, "\n")
end

-- the one way to post: item an itemID (the first in the bags) or an item link (that
-- item), units, each (copper a unit), length 1..3 (T.Lengths)
function WCAHPost(item, units, each, length, quiet) posting.Press(item, units, each, length, quiet) end
-- a post's states, for the page it is pressed on: the post outstanding ({ id, link, units, each,
-- length, state: sent, warned, confirmed, multisell; made, total }), the one that ended last
-- ({ ..., how: created, failed, closed; said, ended }), and the last press that sent nothing
-- ({ item, text, at }); the bus says AUCTION_POST at each change
function T.Posting() return posting.post end
function T.Posted() return posting.last end
function T.PostRefusal() return posting.refusal end
function WCAHCancel(auctionID) T.Cancel(auctionID) end
function WCMailCollect() T.Collect() end

-- The events ---------------------------------------------------------------

local f = CreateFrame("Frame")
for _, e in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "MAIL_SHOW", "MAIL_CLOSED",
	"ITEM_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_ADDED", "COMMODITY_SEARCH_RESULTS_UPDATED",
	"COMMODITY_SEARCH_RESULTS_ADDED", "AUCTION_HOUSE_PURCHASE_COMPLETED", "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE",
	"COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED", "AUCTION_HOUSE_SHOW_ERROR",
	"AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_POST_ERROR", "AUCTION_HOUSE_POST_WARNING",
	"AUCTION_MULTISELL_START", "AUCTION_MULTISELL_UPDATE", "AUCTION_MULTISELL_FAILURE",
	"AUCTION_HOUSE_THROTTLED_MESSAGE_SENT", "AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED",
	"AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", "AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED",
	"AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "OWNED_AUCTIONS_UPDATED",
	"AUCTION_CANCELED", "AUCTION_HOUSE_AUCTIONS_EXPIRED", "PLAYER_LOGIN", "PLAYER_MONEY", "MAIL_INBOX_UPDATE" }) do
	f:RegisterEvent(e)
end
-- the game's other answers a post may draw, recorded while one is outstanding
f:RegisterEvent("UI_ERROR_MESSAGE")
f:RegisterEvent("CHAT_MSG_SYSTEM")
f:SetScript("OnEvent", function(_, event, a, b)
	local answered = posting.Event(event, a, b)
	if event == "UI_ERROR_MESSAGE" or event == "CHAT_MSG_SYSTEM" then return end
	if event == "AUCTION_HOUSE_SHOW" then
		house = WC.House.Here()
		C_Timer.After(0.5, ask)
	elseif event == "AUCTION_HOUSE_CLOSED" then
		purchase.Event("AUCTION_HOUSE_CLOSED")
		for id in pairs(looking) do endLook(id, ("LOOK %d: the auction house closed first."):format(id)) end
		house, cancel = nil, nil
		wipe(skipped)
		wipe(listed)
	elseif event == "PLAYER_LOGIN" or event == "PLAYER_MONEY" then
		-- each character's gold at every change, for the fund's ledger read from another
		-- character and on the PC (tools/market.py visit); GetMoney() at
		-- PLAYER_LOGOUT answered 0 for every character (2026-12-02)
		WowCompanionMarketDB.postTrace = nil -- the one-post trace before the record held every step
		WowCompanionMarketDB.gold = WowCompanionMarketDB.gold or {}
		WowCompanionMarketDB.gold[me()] = GetMoney()
	elseif event == "MAIL_SHOW" or event == "MAIL_CLOSED" then
		mailOpen = event == "MAIL_SHOW"
		if mailOpen then
			WowCompanionMarketDB.mailAt = WowCompanionMarketDB.mailAt or {}
			WowCompanionMarketDB.mailAt[me()] = time()
		end
	elseif event == "MAIL_INBOX_UPDATE" then
		if mailOpen then keepReading() end
	elseif event == "AUCTION_HOUSE_SHOW_ERROR" then
		-- the house's refusal answers whichever press is waiting, an outstanding post first
		if not answered then purchase.Event(event, a) end
	elseif event == "OWNED_AUCTIONS_UPDATED" then
		onOwned()
	elseif event == "AUCTION_CANCELED" then
		onCancelled()
	elseif event == "AUCTION_HOUSE_AUCTIONS_EXPIRED" then
		onExpired(a)
	else
		onLookEvent(event, a)
		onBuyEvent(event, a, b)
	end
end)

-- the controller keyboard's own quantity buy (Simple Controller: Keyboard, which
-- needs nothing of ours) is recorded as any other
if SimpleControllerKeyboard and SimpleControllerKeyboard.OnBought then
	SimpleControllerKeyboard.OnBought(function(id, units, total) bought(id, units, total, true) end)
end
