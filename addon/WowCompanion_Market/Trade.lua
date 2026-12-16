-- dev-load: never (pending purchases, posts and reads belong to the transaction models constructed at login)
-- Trading at the auction house (docs/proposals/ah-trading.md): one buy, one post,
-- the player's listings and their cancel, and one record of
-- what happened. Starting a purchase, posting, bidding and cancelling need the
-- player's press; confirming a quoted commodity price and asking for the listings
-- work from code (measured 2026-11-29). Mail.lua handles mail.
--
-- WowCompanionMarketDB.trades["First Last"], forward only, each { at, ev, house, ... }:
--   bought    id, units, total, commodity, by; an item's also its auction and link, and won when it
--             was a bid's win
--   bid       id, total, auction, by: a bid the house took (the auction not yet won)
--   bidEnd    auction, id, total, how: an open bid ended by what named its auction ("outbid": the house's
--             list named it with another's higher bid, or its word did; the gold back by mail). A bid
--             nothing names again (its auction ended while away) is never ended by guess: it is over
--             once no auction of its time can still run, its outcome not seen. A bid won
--             is a `bought` naming its auction, with won (the house's word, AuctionWon with the auction's
--             ID); WC.Trade.OpenBids(who) the bids still open and their sum (PurchaseModel's OpenBids)
--   buy       buy (its number), step, id, units, by, ...: each step of one purchase (PurchaseModel.lua): asked
--             (limit), quoted (total), sent (total, auction), and how it ended: bought, bid, failed,
--             unavailable, refused (each with why, in few words), cancelled (why), expired (the quote's
--             time ran out), closed, unknown (sent, and still unanswered when the house opened again)
--   post      post (its number), step, id, ...: each step of one post (PostModel.lua): sent (units,
--             each, length, deposit, commodity, cheapest and cheapestUnits: the cheapest other
--             listing in the look of lookAt), pressed (a press while it was outstanding),
--             event (the house's events and the throttle's while it is outstanding), confirmed,
--             and how it ended: created, failed (why), withdrawn (a warned post let go) or unknown (sent, and
--             still unanswered when the house opened again)
--   posted    post, auction, id, name, units, each, bid (its starting bid, when it has one), length (1..3),
--             deposit (asked before posting)
--   cancelled auction, id, units, total, cost, by. Only an AUCTION_CANCELED argument matching
--             the pending auction confirms it. The 2026-11-29 trial saw a different number
--             (docs/proposals/ah-trading.md).
--   expired   auction, id, units
--   unlisted  auction, id, units last active. A listing vanished between full lists at the same
--             house without a proven sellout, cancellation or expiry. WowCompanionMarketDB.listed keeps
--             the last active listings per character and house across visits.
--   sold      auction, id, units, total: increases in the house's sold rows and visible proceeds.
--             Only a sellout covering the known stack ends the listing.
--   collected kind (an invoice's: buyer, seller; returned; outbid: a bid's gold back; taken for an errand), id, count, money, name,
--             written by Mail.lua as each take lands
--             (a seller's invoice is the sale: money after the cut, with the deposit back; a
--             commodity listing sold out may never show as `sold`, measured 2026-11-30)
-- Its money fields (MONEY, below) hold copper; every text of ours says them in coins, "3s10c".
--
-- The acts, each run inside a press of the player's (an errand's, a tool page's: WC.Press); the record
-- is read with WC.Trade.Text(n, who). The caller passes its own source with the order.
--   WC.Trade.Buy(itemID, units, limit, onDone, hold, expect)  a commodity with a maximum average unit price. A displayed total (expect) authorizes that exact price. A change needs another press.
--     WC.Trade.Pending() is the purchase
--     open (its total once quoted); the bus says AH_BUY at each change
--   WC.Trade.BuyListing(auctionID, buyout, itemID)  one listing at its buyout
--   WC.Trade.Bid(auctionID, amount, itemID)  the errand's or Bid page's press on one auction.
--     BidQuote returns its cost, whether that buys it outright, and any reason it cannot proceed.
--     AH_LISTING_TAKEN carries the confirmed bid or buyout record for that auction.
--   WC.Trade.Post(item, units, each, length, quiet, bid)   the one way to post (PostModel.lua): one post
--     The first press requests a fresh book when necessary. A warning needs
--     another review of the same slot. A sent post is answered until the house opens again.
--     (quiet, true: for a page that shows the post's states itself, WC.Trade.Posting; bid: a starting
--     bid, copper a unit, for an item that is not a commodity: the house takes bids from it)
--   WC.Trade.Live(itemID, house)  what our pages' reads of the house hold of an item (asks nothing);
--     LiveText the same as text; a look now is our files' alone (ReadModel.lua, the `look` message)
--   WC.Trade.Cancel(auctionID)     one of the player's listings, inside a press of ours (a cancel errand's,
--     the Counter's Posts): never a macro. Every listing leaving the house is said on the bus as its record
--     line is written, AH_GONE(auction, id, how, by): how "cancelled" (our press's, by its presser),
--     "sold", "expired" or "unlisted". WC.Trade.Gone(auction) is how one left, nil while it is up
--   WC.Trade.Bids(house) the player's bids as the house last listed them ({ at, rows }: ReadModel's;
--     asked as the house opens and after each bid taken, our files' query alone, never agent code's);
--     WC.Trade.OpenBids(who) -> { rows = { { auction, id, total, at, house, leading, over } }, total } from the record
-- What here acts at the house is the player's press and what asks it anything our own files', never
-- agent code, and that is asked once, at the bottom (Core's gate, Engine.lua): the models' presses
-- and T.Cancel do nothing outside a press of the player's (WC.Pressing, opened by WC.Press),
-- and the reads' asks refuse agent code (WC.AgentCode), whatever
-- table or name they were reached through. No list of names refuses them.
-- A hold reserves the next send. Only its release can spend under the
-- reviewed terms. HouseQueue routes an untagged error to the single send
-- awaiting a reply, including a read. A missing reply is never a receipt.
-- Sent orders can still settle while closed. On reopening, unconfirmed
-- orders end unknown without failing their errands.

local _, market = ...
local T = WC.Trade -- begun by Coins.lua
-- Core's gate, taken at load (Engine.lua)
local pressing, agentCode = WC.Pressing, WC.AgentCode

local openHouse = WC.Market.Open
local cancel   -- out until its reply or a full list settles it; still out when the house opens again, it ends unknown
local visit
local function currentVisit()
	if visit and openHouse() == visit.house and UnitGUID("player") == visit.character then return visit end
end
local function activeVisit()
	if not InCombatLockdown() and not agentCode() then return currentVisit() end
end
local posting -- the one post path (below)

local owned, ownedRead, revision = {}, nil, 0
local function invalidate(status)
	ownedRead = { status = status, house = openHouse(), complete = false, revision = revision,
		at = ownedRead and ownedRead.at, character = ownedRead and ownedRead.character }
end
local reads, onOwned, refreshBids
local queue = market.queue

-- Only Market's own work can wait for permission. A later visit owns new reads.
local waiting = {}
local function deferred(fn)
	local here = visit
	if not here or not WC.Held() then return false end
	if waiting[fn] ~= here then
		waiting[fn] = here
		WC.AfterCombat(function()
			if waiting[fn] ~= here then return end
			waiting[fn] = nil
			if currentVisit() == here then fn() end
		end, WC.Held)
	end
	return true
end
queue.Connect(market.Wrap(C_AuctionHouse), activeVisit, deferred)
local function refreshOwned()
	if not visit then return end
	invalidate("pending")
	if not deferred(reads.Owned) then reads.Owned() end
end
function T.AskOwned()
	if not agentCode() then refreshOwned() end
end
function T.AskBids()
	if not agentCode() then refreshBids() end
end

-- an item for text: its link, else its name (WC.ItemName)
local function name(id) return select(2, C_Item.GetItemInfo(id)) or WC.ItemName(id) end
-- never GetMoneyString: its coins are icons, which a strip read strips ("3 10" read as 3g10s)
local money = T.Coins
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
	t.ev, t.at, t.house = ev, time(), t.house or openHouse()
	table.insert(trades(), t)
	if t.auction and (ev == "bought" or ev == "bid") then WC.Send("AH_LISTING_TAKEN", t) end
	return t
end
local function find(ev, auction)
	for _, t in ipairs(trades()) do
		if t.ev == ev and t.auction == auction then return t end
	end
end

-- Buying -------------------------------------------------------------------

local refreshKeyboard
local purchase = WC.PurchaseModel.New({
	stale = function(id) reads.Stale(id) end,
	ah = C_AuctionHouse, gold = GetMoney, name = name, coins = money, queue = queue, house = openHouse,
	busy = function() return posting.post end,
	players = pressing,
	open = activeVisit,
	note = function(ev, t)
		local r = note(ev, t)
		-- the house changed under the look: a buy took a listing, a bid raised the least next
		if ev == "bought" or ev == "bid" then reads.Stale(t.id) end
		if ev == "bought" then WC.Send("AH_BOUGHT", t.id, t.units, t.by, t.house) end
		-- a bid taken carries the longest an auction can still run from now (the very long band's most
		-- seconds, as Market's scans number the bands): what its bid is over by, when nothing names it again
		if ev == "bid" then
			local ok, _, longest = pcall(C_AuctionHouse.GetTimeLeftBandInfo, 3)
			if ok and type(longest) == "number" and longest > 0 then r.longest = longest end
		end
		if ev == "bid" then refreshBids() end
		return r
	end,
	say = function(text) WC.Say(text) end,
	send = function(event, ...)
		if event == "AH_BUY" and refreshKeyboard then refreshKeyboard() end
		WC.Send(event, ...)
	end,
})

-- "First Last", the character logged in, as the record keys them; and a character's record, read
-- only (nil: the one logged in): the other addons read the record through these, never the save
function T.Me() return me() end
function T.Record(who) return trades(who) end
-- a line in this character's record (Mail.lua's collected)
function T.Note(ev, t) return note(ev, t) end

-- The active commodity, listing or bid.
function T.Pending() return purchase.Pending() end
-- the price the house quoted for this many, while the next press would buy them
function T.Quote(itemID, units, by) return purchase.Quote(itemID, units, by) end
-- let the purchase go (the Buy page left, circle): a held quote is cancelled at the house
function T.CancelPurchase(why)
	if not agentCode() then purchase.Cancel(why) end
end
-- Buy eligibility before reserving a turn: total what it would spend, when known; auctionID
-- the listing bought or bid on (nil: bought by its ID)
T.CanBuy = purchase.Can
-- whether the house sells the item by quantity (the game's answer; nil until it has said)
function T.Commodity(itemID) return purchase.Commodity(itemID) end

-- onDone(ok) when the house answers: true bought, false not, nil the house closed or it was let
-- go. hold: the quote waits for the next press even under the limit (the Buy page's two presses).
-- Returns true when something was sent.
function T.Buy(itemID, units, limit, onDone, hold, expect, by)
	return purchase.Buy(itemID, units, limit, onDone, hold, expect, by)
end

-- one listing at its buyout (its auction ID from a look this visit): a press; the answer is
-- AUCTION_HOUSE_PURCHASE_COMPLETED for this exact auction
function T.BuyListing(auctionID, buyout, itemID, by)
	local l = reads.Listed(auctionID)
	if not l or l.mine or l.id ~= itemID or not l.buyout or l.buyout ~= buyout then return end
	return purchase.BuyListing(auctionID, buyout, itemID, by, l.link)
end

-- Only this visit's search knows whether this amount bids or buys the named listing.
function T.BidQuote(auctionID, amount, itemID)
	if type(amount) ~= "number" or not (amount >= 1 and amount < math.huge and amount == math.floor(amount)) then return nil, nil, "Invalid bid" end
	local l = reads.Listed(auctionID)
	if not l then return nil, nil, "Not listed" end
	if l.id ~= itemID then return nil, nil, "Other item" end
	local buys = l.buyout and amount >= l.buyout
	local cost = buys and l.buyout or amount
	local why
	if l.mine or not buys and l.bidder and l.bidder == UnitGUID("player") then why = "Yours"
	elseif not buys and (l.minBid or 0) <= 0 then why = "No bids"
	elseif not buys and amount < l.minBid then why = "Below minimum"
	else why = select(2, T.CanBuy(itemID, 1, cost, nil, auctionID)) end
	return cost, buys, why
end
function T.Bid(auctionID, amount, itemID, by)
	local cost, buys, why = T.BidQuote(auctionID, amount, itemID)
	if why then return WC.Say("Bid: " .. why .. ".") end
	if buys then return T.BuyListing(auctionID, cost, itemID, by) end
	return purchase.Bid(auctionID, amount, itemID, nil, by)
end

local tick = CreateFrame("Frame")
local since = 0
tick:SetScript("OnUpdate", function(_, dt)
	since = since + dt
	if since < 1 then return end
	since = 0
	purchase.Tick()
end)

-- Reading the house ---------------------------------------------------------------
-- Our looks (one item's listings now) and browses, one query of ours at a time and only while the
-- house's throttle is ready (ReadModel.lua, where why). Agent code never calls them (Sandbox.lua); an
-- agent reads what they hold with WC.Trade.Live / LiveText, and asks for a look through the channel
-- (`wow-companion strip --look <id> ...`: the `look` message, below).
local function loaded(id, fn)
	if not C_Item.DoesItemExistByID(id) then return fn(false) end
	Item:CreateFromItemID(id):ContinueOnItemLoad(fn)
end
-- Combat blocks sends. A readable list still belongs to this visit.
local function updateOwned(requested, full)
	local here = currentVisit()
	if not here then return end
	if not requested and not (cancel or ownedRead and (ownedRead.complete or ownedRead.status == "incomplete")) then return end
	invalidate("incomplete")
	local ok, why = true
	if full then ok, why = pcall(onOwned, here.house) end
	if full ~= false and not ownedRead.complete and WC.Held() then
		invalidate("unavailable")
		local blocked = ownedRead
		if not queue.Out("owned") then
			deferred(function()
				if ownedRead ~= blocked then return end
				if not cancel then return refreshOwned() end
				reads.CheckOwned()
				queue.Pump()
			end)
		end
	elseif not ok then WC.Say(tostring(why)) end
	WC.Send("AH_OWNED")
end
local function updateBids(list)
	if list and list.full then
		purchase.BidListed(list)
		for _, e in ipairs(WC.PurchaseModel.BidEnds(trades(), list, openHouse())) do note("bidEnd", e) end
		return
	end
	-- A pending bid can only be settled by evidence from the client,
	-- since its own query would have to wait behind it.
	local b = purchase.Pending()
	if not b or b.kind ~= "bid" then return deferred(refreshBids) end
	return deferred(function()
		if purchase.Pending() == b then
			reads.CheckBids()
			queue.Pump()
		end
	end)
end
reads = WC.ReadModel.New({
	ah = C_AuctionHouse, queue = queue, order = Enum.AuctionHouseSortOrder, agent = agentCode,
	bidsUpdate = updateBids,
	ownedUpdate = updateOwned, deferred = deferred,
	ownedFailed = function()
		invalidate("unavailable")
		deferred(refreshOwned)
		WC.Send("AH_OWNED")
	end,
	house = openHouse,
	home = function() return UnitFactionGroup("player") end,
	looks = function(h)
		local db = WowCompanionMarketDB
		db.looks = db.looks or {}
		db.looks[h] = db.looks[h] or {}
		return db.looks[h]
	end,
	now = time, after = C_Timer.After, name = name, coins = money, send = WC.Send,
	plainName = function(id) return (C_Item.GetItemInfo(id)) end,
	loaded = loaded,
	fail = function(err) geterrorhandler()(err) end,
	-- the bids list is the character's own at a house: kept by both
	bids = function(h)
		local db = WowCompanionMarketDB
		db.bidLists = db.bidLists or {}
		db.bidLists[me()] = db.bidLists[me()] or {}
		local mine = db.bidLists[me()]
		mine[h] = mine[h] or {}
		return mine[h]
	end,
	me = function() return UnitGUID("player") end,
})
-- T.Look(itemID, onDone, key): onDone(text, look) once the house answered, or (text) with why not; key
-- (optional) one version's exact item key (a bag item's), its look kept as T.As(key) (else the item's
-- ID). AH_LOOK(as) announces each batch or a failure. Fresh is this visit's latest request only;
-- Looking(as) includes queued reads and incomplete requests.
-- T.Browse({ words, filters }): the house asked what it lists (filters: a category's itemClassFilters); T.Browsed() -> { [itemID] = { up, low,
-- at } } this visit, the bus saying AH_BROWSED as each browse ends. T.Fresh(itemID, seconds).
-- T.Live(itemID, house) -> the newest look (any age), this visit's browse of it; T.LiveText(itemID, house)
-- the same as text, each with its age.
T.Look, T.Browse, T.Browsed, T.Fresh, T.Looking = reads.Look, reads.Browse, reads.Browsed, reads.Fresh, reads.Looking
T.As = WC.ReadModel.As
-- T.LookKey(itemID, loc) -> key, as: the look of a bag item, its exact item key (GetItemKeyFromItem: its
-- version's) and what that look is kept as; the bare one with no location or key. Sell's rows and the
-- post read the same look by it.
function T.LookKey(id, loc)
	local ok, key = false, nil
	if loc then ok, key = pcall(C_AuctionHouse.GetItemKeyFromItem, loc) end
	if ok and key then return key, T.As(key) end
	return nil, id
end
-- T.LookItem(itemID, onDone): every version's listings (equipment browsed anew by name first),
-- onDone(look, why, reason); T.FreshItem(itemID, seconds) merges current batches, partial until complete.
-- T.LookingItem(itemID), T.FailedItem(itemID) as Looking and LookFailed.
T.LookItem, T.FreshItem, T.LookingItem, T.FailedItem = reads.LookItem, reads.FreshItem, reads.LookingItem, reads.FailedItem
-- T.LookFailed(itemID) -> { why, at } when its last look this visit read nothing (unanswered, not sent)
T.LookFailed = reads.Failed
T.Live, T.LiveText, T.LookText = reads.Live, reads.LiveText, reads.LookText

-- The player's bids ------------------------------------------------------------
-- T.Bids(house): the house's list of them as last read (default the house open, else the player's
-- faction's); T.OpenBids(who): the bids the record holds open and their sum (another addon's gate
-- counts gold out on bids with it). T.AskBids() asks the house for its list (ReadModel's one query at
-- a time), the auction IDs of the open bids made at this house given with it, and notes what the
-- list ends (PurchaseModel's BidEnds); AH_BIDS follows the record update.
T.Bids = reads.BidsRead
-- the record's bids not ended (PurchaseModel's OpenBids): rows, each `leading` when the house's list
-- as last read names it the player's, `over` when its auction can no longer run (the house's longest
-- time left as its bid was taken, after the bid or a later list naming it); total, the gold of those not over
-- a character's bids list at a house as last read (nil: none kept)
local function bidsListOf(who)
	return function(h)
		if not who or who == me() then
			local read = reads.BidsRead(h)
			if read and read.full then return read end
			return
		end
		local kept = (WowCompanionMarketDB.bidLists or {})[who]
		return kept and kept[h] and kept[h].read or nil
	end
end
function T.OpenBids(who)
	local rows, total, ended = WC.PurchaseModel.OpenBids(trades(who), time(), bidsListOf(who))
	return { rows = rows, total = total, ended = ended }
end
-- whether this visit's search read that auction (its buyout known as the house holds it now): a press
-- on it acts on nothing read before the house was opened
function T.Listed(auctionID) return reads.Listed(auctionID) ~= nil end
-- Blizzard's own window asks of at most this many auctions (MaxNumActiveBidsTracked)
local BIDS_ASKED = 100
function refreshBids()
	if not visit or deferred(refreshBids) then return end
	local h = visit.house
	local ids = {}
	local pending = purchase.Pending()
	if pending and pending.kind == "bid" and pending.state == "sent" then
		ids[1] = pending.auctionID
	end
	local rows = WC.PurchaseModel.OpenBids(trades(), time(), bidsListOf())
	-- the newest first, when there are more than the house is asked of
	for i = #rows, 1, -1 do
		local o = rows[i]
		if o.house == h and not o.over and o.auction ~= ids[1] and #ids < BIDS_ASKED then ids[#ids + 1] = o.auction end
	end
	reads.Bids(ids, function(why) if why then deferred(refreshBids) end end)
end
-- The house's word on one auction of the player's bids (AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION:
-- the notification, its text, the auction's ID), wherever the player stands: won, the bid is a
-- purchase; outbid, it is over. The last 20 are kept as they came (bidNotices: at, kind, auction),
-- for what this build sends is not measured yet: whether the auction's ID comes with each.
local function onBidNotice(kind, auction)
	local db = WowCompanionMarketDB
	db.bidNotices = db.bidNotices or {}
	table.insert(db.bidNotices, { at = time(), kind = kind, auction = auction })
	while #db.bidNotices > 20 do table.remove(db.bidNotices, 1) end
	local N = Enum.AuctionHouseNotification
	local how = N and (kind == N.AuctionWon and "won" or kind == N.AuctionOutbid and "outbid") or nil
	if not how then return end
	-- an auction our own purchase is out on (a bid's auction bought out): the purchase's record is its
	-- own, as the house answers it
	local p = purchase.Pending()
	if p and p.auctionID == auction and p.state == "sent" then return end
	local ev, t, at = WC.PurchaseModel.BidNoticed(trades(), how, auction)
	if not ev then return end
	note(ev, t).house = at
	if ev == "bought" then WC.Send("AH_BOUGHT", t.id, 1, nil, t.house) end
	WC.Send("AH_BIDS")
end

-- An agent's ask (src/strip.rs's `strip --look`): { kind = "look", items = { itemID ... }, key }. The
-- query goes out from this file, never agent code; the answer is a strip opening with the ask's key:
-- each item's live listings and client tooltip. Links are available even away from the house.
if WC.Link then
	WC.Link.Handle("look", function(inbox)
		local function answer(text)
			WowCompanion_Strip.Send(("WCREQ %s\n%s"):format(tostring(inbox.key), text), 8)
		end
		if InCombatLockdown() then return answer("Blocked in combat") end
		local ids = {}
		for _, v in ipairs(inbox.items or {}) do ids[#ids + 1] = tonumber(v) end
		local function complete(text)
			if InCombatLockdown() then return answer("Blocked in combat") end
			local out = { text }
			for _, id in ipairs(ids) do
				local _, link = C_Item.GetItemInfo(id)
				local tip = WC.Style.ItemTip(link or ("item:" .. id))
				out[#out + 1] = (link or ("item:" .. id .. " (unavailable)")) .. " " .. (tip.kind or "")
				for _, line in ipairs(tip) do out[#out + 1] = line.left .. (line.right and (" " .. line.right) or "") end
			end
			answer(table.concat(out, "\n"))
		end
		reads.Read(ids, function(text)
			local pending = #ids
			local function ready()
				pending = pending - 1
				if pending == 0 then complete(text) end
			end
			for _, id in ipairs(ids) do loaded(id, ready) end
		end)
		return ("look: %d item(s)%s"):format(#ids, openHouse() and "" or ", the house closed")
	end)
end

-- Posting ------------------------------------------------------------------

-- The game's names of the three lengths, shortest first (a post's `length` is the index)
function T.Lengths() return { AUCTION_DURATION_ONE, AUCTION_DURATION_TWO, AUCTION_DURATION_THREE } end

-- Bag-item auction eligibility: defer to WowCompanion_Bags ("bagsEval") when loaded,
-- otherwise apply standalone safety checks (unbound, unlocked, not in an equipment set,
-- not a quest item).
local secret = issecretvalue or function() return false end
local function basicClassify(bag, slot, info)
	info = info or C_Container.GetContainerItemInfo(bag, slot)
	if secret(info) then return "keep", "item details unavailable" end
	if not info then return "empty" end
	if secret(info.itemID) or not info.itemID then return "keep", "item details unavailable" end
	if info.isBound then return "keep", "bound" end
	if info.isLocked then return "keep", "locked" end
	if C_Container.GetContainerItemEquipmentSetInfo then
		local inSet, sets = C_Container.GetContainerItemEquipmentSetInfo(bag, slot)
		if inSet then return "sets", sets end
	end
	if C_Container.GetContainerItemQuestInfo then
		local q = C_Container.GetContainerItemQuestInfo(bag, slot)
		if q and (q.isQuestItem or q.questID) then return "quest", "a quest item" end
	end
	if C_Item and C_Item.GetItemInfoInstant then
		local _, _, _, _, _, class = C_Item.GetItemInfoInstant(info.itemID)
		if secret(class) or not class then return "keep", "item details unavailable" end
		if class == 12 then return "quest", "a quest item" end
	end
	if not secret(info.quality) and info.quality == 0 then return "sell", "junk" end
	return "other", nil, info
end
local function safeBasic(bag, slot, info)
	local ok, v, why, cand = pcall(basicClassify, bag, slot, info)
	if not ok then return "keep", "item details unavailable" end
	return v, why, cand
end
function T.EligibleBag(v)
	local eval = WC.Use and WC.Use("bagsEval")
	if eval then return eval.Eligible(v) end
	return v == "sell" or v == "auction" or v == "other" or v == "mats" or v == "use"
end
function T.ClassifyBag(bag, slot, info)
	local eval = WC.Use and WC.Use("bagsEval")
	if eval then return eval.Classify(bag, slot) end
	return safeBasic(bag, slot, info)
end
function T.VerdictTitle(v)
	local eval = WC.Use and WC.Use("bagsEval")
	if eval and eval.Title then return eval.Title(v) end
	return v
end

-- Bind the exact bag instance. Commodity dispatch can draw across stacks,
-- so the identity includes every contributing stack and its eligibility.
local function inBags(item, original)
	local loc, info, key
	local ids, eligible = {}, 0
	local eval = WC.Use and WC.Use("bagsEval")
	for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local i = C_Container.GetContainerItemInfo(bag, slot)
			if i and (item == i.itemID or item == i.hyperlink) then
				local at = ItemLocation:CreateFromBagAndSlot(bag, slot)
				local guid = C_Item.GetItemGUID(at)
				local k = T.LookKey(i.itemID, at)
				if not guid or not k or not i.hyperlink or not i.stackCount or i.stackCount < 1 then return end
				if key and key ~= T.As(k) then return end
				key = T.As(k)
				local okSlot = eval and eval.Eligible(eval.Verdict(bag, slot)) or not eval and T.EligibleBag(safeBasic(bag, slot, i))
				if not i.isBound and not i.isLocked and okSlot then
					eligible = eligible + i.stackCount
					ids[#ids + 1] = table.concat({bag, slot, guid, i.stackCount, i.hyperlink}, ":")
					if not loc and (not original or original:IsBagAndSlot() and original.bagID == bag and original.slotIndex == slot) then
						loc, info = at, i
					end
				end
			end
		end
	end
	if info then
		info.eligible = eligible
		return loc, info, table.concat(ids, "|")
	end
end

local function stock(info, commodity)
	if commodity then return end
	local rows, state = T.Listings()
	if not state.complete then return "Reading" end
	local price = WC.Use("price")
	local key = price and price.kind(info.hyperlink)
	if not key then return "Unknown version" end
	for _, a in ipairs(rows) do
		if a.status == "active" and a.id == info.itemID then
			local other = a.link and price.kind(a.link)
			if not other then return "Unknown version" end
			if other == key then return "One up already" end
		end
	end
end
posting = WC.PostModel.New({
	ah = C_AuctionHouse, status = Enum.ItemCommodityStatus, find = inBags, stock = stock,
	recorded = function(id) return find("posted", id) end, coins = money, now = time, queue = queue, house = openHouse,
	players = pressing,
	open = activeVisit,
	looking = function(id, loc) return T.Looking(select(2, T.LookKey(id, loc))) end,
	gold = GetMoney,
	note = function(ev, t)
		if ev == "posted" then reads.Stale(t.id) end
		return note(ev, t)
	end,
	serial = function() return #trades() + 1 end,
	-- the item's own look: the one Sell reads (T.LookKey), never another (a look kept under the bare ID
	-- while Sell read the exact key's made every post ask the house again: "Press again to post",
	-- 2026-12-06)
	fresh = function(id, loc) return T.Fresh(select(2, T.LookKey(id, loc))) end,
	look = function(id, fn, loc) T.Look(id, fn, (T.LookKey(id, loc))) end,
	say = function(text) WC.Say(text) end,
	send = WC.Send,
	owned = refreshOwned,
	lengths = T.Lengths,
	warning = function() return ((CONFIRM_AUCTION_POSTING_TEXT or ""):gsub("|n", " ")) end,
	error = function() return ((AUCTION_POSTING_ERROR_TEXT or ""):gsub("|n", " ")) end,
})

-- The listings, and their cancel -------------------------------------------

-- the player's listings as the house last sent them (asked as it opens and after
-- each post and cancel): { auction, id, key (its item key: the exact version, what a look of it asks
-- by: T.Look's key), link, units, total, each, status ("active" or "sold"), left (seconds) }. The
-- house's buyoutAmount here is a unit's price while the listing is active (8 Smallfish posted at 89c each read 89, 2026-12-05) and the sale's total once sold (a sold row
-- of 28 Mageweave read 11172, 3s 99c each, 2026-11-30).
function T.Listings()
	local h = openHouse() or UnitFactionGroup("player")
	if not ownedRead or ownedRead.house ~= h then return {}, { status = "unavailable", complete = false } end
	return owned, ownedRead
end

-- how: "cancelled" (the house's answer named it), "failed" (the listing left otherwise: sold, expired) or
-- "unknown" (nothing says what became of the press: never its failure, for it may have gone through)
local function finishCancel(how, why)
	local c = cancel
	cancel = nil
	queue.Done(c, how, c.auction)
	if how ~= "cancelled" then
		WC.Say(("Cancel of %s x%d: %s."):format(c.name, c.units, why))
		if how == "failed" then WC.Send("AH_PRESS_FAILED", c.by, why) end
	else
		note("cancelled", { auction = c.auction, id = c.id, units = c.units, total = c.total, cost = c.cost, by = c.by, house = c.house })
		refreshOwned()
		WC.Send("AH_GONE", c.auction, c.id, "cancelled", c.by)
		reads.Stale(c.id)
		WC.Say(("Cancelled %s x%d (cost %s; the deposit is lost); it comes back by mail."):format(
			c.name, c.units, money(c.cost)))
	end
	WC.Send("AH_CANCEL")
end

function onOwned(h)
	local n = C_AuctionHouse.GetNumOwnedAuctions()
	if type(n) ~= "number" or n < 0 or n ~= math.floor(n) then return end
	local rows, active, seen = {}, {}, {}
	for i = 1, n do
		local a = C_AuctionHouse.GetOwnedAuctionInfo(i)
		if not (a and a.auctionID and a.auctionID > 0 and a.itemKey and a.itemKey.itemID and a.itemKey.itemID > 0
			and a.quantity and a.quantity > 0
			and a.buyoutAmount and a.buyoutAmount > 0) then return end
		local sold = a.status == Enum.AuctionStatus.Sold
		if not sold and (a.status ~= Enum.AuctionStatus.Active or active[a.auctionID]) then return end
		local units, id = a.quantity, a.itemKey.itemID
		local total = sold and a.buyoutAmount or a.buyoutAmount * units
		local row = { auction = a.auctionID, id = id, key = a.itemKey, link = a.itemLink, units = units,
			total = total, each = total % units == 0 and total / units or nil,
			status = sold and "sold" or "active", left = a.timeLeftSeconds }
		rows[i] = row
		local s = seen[a.auctionID] or { id = id, sold = 0, soldTotal = 0, recorded = 0, gross = 0 }
		if s.id ~= id then return end
		seen[a.auctionID] = s
		if sold then
			s.sold, s.soldTotal = s.sold + units, s.soldTotal + total
		else
			active[a.auctionID] = row
		end
	end
	owned, revision = rows, revision + 1
	ownedRead = { status = n == 0 and "completed-empty" or "ready", complete = true,
		house = h, character = me(), at = time(), revision = revision }
	local db = WowCompanionMarketDB
	db.listed = db.listed or {}
	db.listed[me()] = db.listed[me()] or {}
	local previous, up, gone = db.listed[me()][h] or {}, {}, {}
	for auction, a in pairs(previous) do
		if not seen[auction] then seen[auction] = { id = a.id, sold = 0, soldTotal = 0, recorded = 0, gross = 0 } end
	end
	-- Sold rows can disappear as proceeds are mailed. Only an increase over
	-- all sales already recorded for this auction proves additional units.
	for _, t in ipairs(trades()) do
		local s = seen[t.auction]
		if s and s.id == t.id and (not t.house or t.house == h) then
			if t.ev == "sold" then
				s.recorded, s.gross = s.recorded + t.units, s.gross + t.total
			elseif t.ev == "posted" then
				s.size = t.units
				if active[t.auction] then active[t.auction].deposit = t.deposit end
			elseif t.ev == "cancelled" or t.ev == "expired" then
				s.ended = true
			end
		end
	end
	for auction, s in pairs(seen) do
		local a, prior = active[auction], previous[auction]
		local size = math.max(s.size or 0, prior and (prior.size or prior.units) or 0)
		if a then
			-- Keep the largest stack actually seen, even when old sold rows fall away.
			up[auction] = { id = a.id, units = a.units, size = math.max(size, a.units + math.max(s.recorded, s.sold)) }
		end
		local units, total = s.sold - s.recorded, s.soldTotal - s.gross
		if units > 0 then
			local sellout = not a and not s.ended and size > 0 and s.sold >= size
			note("sold", { auction = auction, id = s.id, units = units, total = math.max(0, total), sellout = sellout or nil })
			if sellout then gone[auction] = "sold" end
		end
		if prior and not a and not s.ended and not gone[auction] then
			note("unlisted", { auction = auction, id = prior.id, units = prior.units })
			gone[auction] = "unlisted"
		end
	end
	local through = #trades()
	for _, a in pairs(up) do a.through = through end
	db.listed[me()][h] = up
	if cancel then
		local a = active[cancel.auction]
		if a then cancel.units, cancel.total = a.units, a.total
		elseif gone[cancel.auction] == "sold" then finishCancel("failed", "sold")
		else finishCancel("unknown", "gone; cancellation unconfirmed") end
	end
	for auction, how in pairs(gone) do WC.Send("AH_GONE", auction, seen[auction].id, how) end
end

-- Cancellation eligibility before reserving a turn: true, nil, the listing, its cost | false, why. The
-- listing is its active row (a commodity's auction sold in part is also its sold rows, under one ID)
function T.CanCancel(auctionID)
	if not activeVisit() then return false, "Not here" end
	if queue.Busy() or posting.post then return false, "Busy" end
	if not (ownedRead and ownedRead.complete and ownedRead.house == openHouse()) then return false, "Reading" end
	local a
	for _, x in ipairs(owned) do if x.auction == auctionID and x.status == "active" then a = x end end
	if not a then return false, "Gone" end
	if not C_AuctionHouse.CanCancelAuction(auctionID) then return false, "No cancel" end
	local cost = C_AuctionHouse.GetCancelCost(auctionID)
	if type(cost) ~= "number" or cost < 0 or cost % 1 ~= 0 then return false, "Fee unavailable" end
	if cost > GetMoney() then return false, "Gold" end
	return true, nil, a, cost
end
function T.Cancelling() return cancel end

-- How a listing left the house, as the record
-- ended it, nil while it is up. The newest fact wins: a full list read after the record's line that still
-- holds the listing active says it is up
local GONE = { cancelled = true, expired = true, unlisted = true }
function T.Gone(auction)
	local record = trades()
	for i = #record, 1, -1 do
		local t = record[i]
		if t.auction == auction and (GONE[t.ev] or t.sellout) then
			local lists = WowCompanionMarketDB.listed
			for house, up in pairs(lists and lists[me()] or {}) do
				local a = up[auction]
				if a and (not t.house or t.house == house) then
					-- Older snapshots have no record position. An unlisting removes its
					-- auction from that house's snapshot in the same update.
					if a.through and i <= a.through or not a.through and t.ev == "unlisted" then return nil end
				end
			end
			return t.ev
		end
	end
end
-- a press refused before anything was sent: said, and a failure of whoever pressed unless only for now
local FOR_NOW = { Busy = true, Reading = true }
function T.Cancel(auctionID, by)
	if not pressing() then return WC.Say("Cancel: the player's press alone.") end
	local ok, why, a, cost = T.CanCancel(auctionID)
	if ok and not queue.Ready() then ok, why = false, "Busy" end
	if not ok then
		WC.Say(("Cancel: %s."):format(why))
		if not FOR_NOW[why] then WC.Send("AH_PRESS_FAILED", by, why) end
		return
	end
	cancel = { auction = auctionID, id = a.id, name = a.link or name(a.id), units = a.units, total = a.total,
		cost = cost, by = by, house = openHouse() }
	queue.Press(cancel, function(ah) ah.CancelAuction(auctionID) end, function(err)
		finishCancel("failed", err)
	end)
	if cancel then WC.Send("AH_CANCEL") end
end

local function onExpired(auctionID)
	local p = find("posted", auctionID)
	local h = p and p.house
	for _, a in ipairs(owned) do
		if a.auction == auctionID and a.status == "active" then p, h = a, ownedRead.house break end
	end
	if not p or find("expired", auctionID) then return end
	note("expired", { auction = auctionID, id = p.id, units = p.units, house = h })
	if cancel and cancel.auction == auctionID then finishCancel("failed", "expired") end
	refreshOwned()
	WC.Send("AH_GONE", auctionID, p.id, "expired")
end

-- Reading the record -------------------------------------------------------

-- every character's purchases and cancels at a house between two times, for the
-- market's history: bought[id] = { units (commodities), buyouts = { [buyout] = n } },
-- cancelled[id] = { [each] = units }, each the listing's total over its units
local function ownTrades(where, from, to)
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

market.OnOwnTrades(ownTrades)

-- this account's other characters with recorded gold
function T.Characters()
	local out, self = {}, me()
	for name in pairs(WowCompanionMarketDB.gold or {}) do
		if name ~= self then out[#out + 1] = name end
	end
	table.sort(out)
	return out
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

-- a record entry's fields as text, `k=v` sorted, its money in coins (MONEY: the record's
-- fields that hold copper, as the header above lists them)
local MONEY = { each = true, total = true, cost = true, deposit = true, money = true, limit = true,
	cheapest = true, buyout = true, bid = true, minBid = true, expect = true }
local function fields(t, skip)
	local parts = {}
	for k, v in pairs(t) do
		if not skip[k] then
			parts[#parts + 1] = k .. "=" .. (MONEY[k] and type(v) == "number" and money(v) or tostring(v))
		end
	end
	table.sort(parts)
	return table.concat(parts, " ")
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
	local lines = { here and ("%s: %s, house %s"):format(who, money(GetMoney()), openHouse() or "closed")
		or ("%s (not logged in: gold and listings unknown here)"):format(who), "== listings ==" }
	local rows, read = T.Listings()
	if here and not read.complete then lines[#lines + 1] = "Listings " .. read.status end
	if here and read.at then lines[#lines + 1] = "Last read " .. date("%m-%d %H:%M", read.at) end
	for _, a in ipairs(here and rows or {}) do
		lines[#lines + 1] = ("%d %s x%d for %s total, %s%s"):format(a.auction, name(a.id), a.units, money(a.total),
			a.status, a.left and (", " .. math.floor(a.left / 60) .. " min left") or "")
	end
	lines[#lines + 1] = "== record =="
	local list = trades(who)
	for i = math.max(1, #list - (n or 40) + 1), #list do
		local t = list[i]
		lines[#lines + 1] = ("%s %s %s"):format(date("%m-%d %H:%M", t.at), t.ev, fields(t, { at = true, ev = true }))
	end
	return table.concat(lines, "\n")
end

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
			out[#out + 1] = ("%s %s %s"):format(date("%H:%M:%S", t.at), t.ev,
				fields(t, { at = true, ev = true, post = true, house = true }))
		end
	end
	return table.concat(out, "\n")
end

-- the one way to post: item an itemID (the first in the bags) or an item link (that
-- item), units, each (copper a unit), length 1..3 (T.Lengths)
function T.Post(item, units, each, length, quiet, bid, by, expected)
	posting.Press(item, units, each, length, quiet, bid, by, expected)
end
function T.Posting() return posting.post end
-- Post eligibility before reserving a turn.
function T.CanPost(item, units, each, length, bid) return posting.Can(item, units, each, length, bid) end
-- A fixed-price order's state, never a submit: "House warns" or "Ready" with its deposit and link,
-- else why not in a word ("Reading" while its listings are read). Its press reads the listings first
-- itself when none is fresh.
function T.PostQuote(id, units, each, length, bid, by)
	local r, why = posting.Review(id, units, each, length, bid, by)
	if not r then return why end
	return r.confirm and "House warns" or "Ready", r.deposit, r.link, r.identity, r.confirm and r.confirm.n
end
-- T.PostLook(id, onDone): the listings a post of the item in the bags reads (its own version's, the
-- look its press reads: T.LookKey) asked of the house, onDone(failed) as the look ends; false when
-- nothing was asked (the house closed, the item not in the bags, or a fresh look held)
function T.PostLook(id, onDone)
	local loc = openHouse() and inBags(id)
	if not loc then return false end
	local key, as = T.LookKey(id, loc)
	local l = T.Fresh(as)
	if l and l.full then return false end
	T.Look(id, function(_, l)
		WC.Send("AH_LOOK", as)
		onDone(l == nil)
	end, key)
	return true
end
-- Reserve on button down. Recheck the terms and readiness at release.
T.Ready = queue.Ready
function T.Hold()
	if activeVisit() then return queue.Hold() end
end
function T.Posted() return posting.last end
function T.PostRefusal() return posting.refusal end

-- One live batch at a time. Load item data before asking for an idle turn.
local batch
local function deliver(fn, answers, why)
	if not fn then return end
	local function run()
		local ok, err = pcall(fn, answers, why)
		if not ok then geterrorhandler()(err) end
	end
	if WC.Held() then WC.AfterCombat(run, WC.Held) else run() end
end

local function failure(id, reason, why)
	return { id = id, ok = false, reason = reason, why = why }
end

local function finish(job, reason, why)
	if job ~= batch then return end
	batch = nil
	queue.WhenIdle(nil)
	for i = job.index, #job.ids do
		local id = job.ids[i]
		job.answers[id] = failure(id, reason, why)
	end
	if job.fn then C_Timer.After(0, function() deliver(job.fn, job.answers, why) end) end
end
local function closeSearch()
	if batch then finish(batch, "closed", "the auction house closed first") end
end

local function advance()
	local job = batch
	if not job or deferred(advance) then return end
	if job.visit ~= currentVisit() then return closeSearch() end
	local id = job.ids[job.index]
	local function current() return job == batch and job.ids[job.index] == id end
	local function done(look, why, reason)
		if not current() then return end
		if look then
			local first = look.rows[1]
			job.answers[id] = { id = id, ok = true, lowest = first and first.each, listed = look.total,
				bidOnly = not first and #look.bids > 0, full = look.full == true,
				commodity = look.commodity, at = look.at, house = look.house }
		else
			job.answers[id] = failure(id, reason or "failed", why)
		end
		job.index = job.index + 1
		if reason == "unanswered" or reason == "unsent" then
			return finish(job, "unsent", why)
		end
		if job.index > #job.ids then return finish(job) end
		C_Timer.After(0, function() if batch == job then advance() end end)
	end
	local function preparationFailed(why, reason)
		if not current() then return end
		reads.FailItem(id, why)
		done(nil, why, reason)
	end
	local admitted
	local function grant()
		if not current() then return end
		if job.wanted then
			local ok, wanted = pcall(job.wanted, id, job.visit.house)
			if not current() then return end
			if not ok or not wanted or reads.FreshItem(id) or reads.LookingItem(id) or reads.FailedItem(id) then
				return finish(job, "unsent", "Price no longer needed")
			end
		end
		if purchase.Pending() then return done(nil, "Purchase pending", "unsent") end
		admitted = true
		local ok, err = pcall(function()
			reads.LookItem(id, done, C_AuctionHouse.MakeItemKey(id))
		end)
		if not ok then preparationFailed(tostring(err)) end
	end
	C_Timer.After(WC.ReadModel.WAIT, function()
		if not admitted then preparationFailed("Search not dispatched", "unsent") end
	end)
	local ok, err = pcall(loaded, id, function(exists)
		if exists == false then return preparationFailed("Unknown item") end
		if current() then queue.WhenIdle(grant) end
	end)
	if not ok then preparationFailed(tostring(err)) end
end

local function normalize(items)
	if type(items) == "number" then items = { items } end
	if type(items) ~= "table" then return nil, "Expected an item ID or list" end
	local ids, seen, n = {}, {}, 0
	for k in pairs(items) do
		if type(k) ~= "number" or k < 1 or k % 1 ~= 0 then return nil, "Invalid list" end
		n = n + 1
	end
	for i = 1, n do
		local id = rawget(items, i)
		if type(id) ~= "number" or id < 1 or id % 1 ~= 0 then return nil, "Invalid item ID" end
		if not seen[id] then
			seen[id] = true
			ids[#ids+1] = id
		end
	end
	return ids, seen
end

function WC.Market.Search(items, onAnswer, wanted)
	if onAnswer ~= nil and type(onAnswer) ~= "function" or wanted ~= nil and type(wanted) ~= "function" then
		return false, "Expected a function"
	end
	local ids, seen = normalize(items)
	if not ids then deliver(onAnswer, nil, seen) return false, seen end
	if #ids == 0 then deliver(onAnswer, {}) return true end
	local here, held = currentVisit(), WC.Held()
	local why = not here and "House closed" or held or batch and "Search busy"
	if why then
		local reason = not here and "closed" or held and "combat" or "busy"
		local answers = {}
		for _, id in ipairs(ids) do answers[id] = failure(id, reason, why) end
		deliver(onAnswer, answers, why)
		return false, why
	end
	local job = { visit = here, ids = ids, seen = seen, index = 1, answers = {}, fn = onAnswer, wanted = wanted }
	batch = job
	C_Timer.After(0, function() if batch == job then advance() end end)
	return true
end

function WC.Market.Searching(id)
	if not id then return batch ~= nil or reads.Looking() end
	return batch and batch.seen[id] or reads.LookingItem(id)
end

-- The events ---------------------------------------------------------------

local f = CreateFrame("Frame")
for _, e in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "ITEM_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_ADDED", "COMMODITY_SEARCH_RESULTS_UPDATED",
	"COMMODITY_SEARCH_RESULTS_ADDED", "AUCTION_HOUSE_PURCHASE_COMPLETED", "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE",
	"COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED", "AUCTION_HOUSE_SHOW_ERROR",
	"AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_POST_ERROR", "AUCTION_HOUSE_POST_WARNING",
	"PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "BAG_UPDATE_DELAYED",
	"AUCTION_HOUSE_THROTTLED_MESSAGE_SENT", "AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED",
	"AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", "AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED",
	"AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "OWNED_AUCTIONS_UPDATED",
	"AUCTION_CANCELED", "AUCTION_HOUSE_AUCTIONS_EXPIRED", "PLAYER_LOGIN", "PLAYER_MONEY",
	"AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", "AUCTION_HOUSE_BROWSE_FAILURE", "BID_ADDED",
	"AUCTION_HOUSE_SHOW_NOTIFICATION", "BIDS_UPDATED", "AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION" }) do
	f:RegisterEvent(e)
end
-- the game's other answers a post may draw, recorded while one is outstanding
f:RegisterEvent("UI_ERROR_MESSAGE")
f:RegisterEvent("CHAT_MSG_SYSTEM")

f:SetScript("OnEvent", function(_, event, a, b, c)
	if event == "AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION" then return onBidNotice(a, c) end
	if event == "PLAYER_REGEN_DISABLED" then
		purchase.Cancel("visit interrupted")
		posting.Withdraw()
	end
	posting.Event(event, a, b)
	if event == "UI_ERROR_MESSAGE" or event == "CHAT_MSG_SYSTEM" then return end
	if event == "AUCTION_HOUSE_SHOW" then
		visit = nil
		purchase.Event(event)
		if cancel then finishCancel("unknown", "the house never answered; see your listings") end
		closeSearch()
		reads.Event(event)
		queue.Event(event)
		visit = { house = openHouse(), character = UnitGUID("player") }
		owned, ownedRead = {}, nil
		refreshOwned()
		return refreshBids()
	elseif event == "AUCTION_HOUSE_CLOSED" then
		visit = nil
		closeSearch()
		purchase.Event("AUCTION_HOUSE_CLOSED")
		reads.Event(event)
	elseif event == "PLAYER_LOGIN" or event == "PLAYER_MONEY" then
		-- each character's gold at every change, read from another character and on the PC;
		-- GetMoney() at PLAYER_LOGOUT answered 0 for every character (2026-12-02)
		WowCompanionMarketDB.gold = WowCompanionMarketDB.gold or {}
		WowCompanionMarketDB.gold[me()] = GetMoney()
	elseif event == "BID_ADDED" or event == "AUCTION_HOUSE_SHOW_NOTIFICATION" and
		Enum.AuctionHouseNotification and a == Enum.AuctionHouseNotification.BidPlaced then
		refreshBids()
	elseif event == "AUCTION_CANCELED" then
		if cancel and a == cancel.auction then finishCancel("cancelled") end
	elseif event == "AUCTION_HOUSE_AUCTIONS_EXPIRED" then
		onExpired(a)
	else
		purchase.Event(event, a, b)
		if event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then reads.Unlist(a) end
		reads.Event(event, a)
	end
	queue.Event(event, a)
end)

-- A keyboard press can act only on its own quote. Market alone listens for the answer.
if SimpleControllerKeyboard then
	local press = WC.Press
	refreshKeyboard = SimpleControllerKeyboard.SetBuyer({
		search = function(words)
			reads.Search(words, function(why) if why then WC.Say(why) end end)
		end,
		buy = function(id, n, quote)
			if purchase.Pending() ~= quote then
				WC.Say("Auction house busy.")
				return
			end
			if not purchase.Commodity(id) then return end
			if quote and not purchase.Quote(id, n, "keyboard") then return end
			if press("Keyboard buy", purchase.Buy, id, n, nil, nil, true, quote and quote.total, "keyboard") then
				return purchase.Pending()
			end
		end,
		cancel = function(quote)
			if purchase.Pending() == quote then T.CancelPurchase("keyboard closed") end
		end,
	})
end
