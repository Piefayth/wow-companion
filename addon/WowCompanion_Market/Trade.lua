-- dev-load: never (pending purchases, posts and reads belong to the transaction models constructed at login)
-- Trading at the auction house (docs/proposals/ah-trading.md): one buy, one post,
-- the player's listings and their cancel, and one record of
-- what happened. Starting a purchase, posting, bidding and cancelling need the
-- player's press; confirming a quoted commodity price and asking for the listings
-- work from code (measured 2026-11-29). The mail is Mail.lua's. Every notice is the
-- house's answer, never the request.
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
--   cancelled auction, id, units, total (the listing's, as the house gives it), cost, by
--   expired   auction, id, units
--   unlisted  auction, id, units: a listing of this character's that a full list of the house's showed up
--             and a later full list at that house no longer does (sold out, expired, or cancelled in Blizzard's own
--             window: the house's AUCTION_CANCELED does not name the auction, measured 2026-11-29),
--             written unless the record already ended it (cancelled, expired). The listings up as last
--             read are kept per character and house (WowCompanionMarketDB.listed), so one gone while away
--             is seen at the next visit's list
--   sold      auction, id, units, total: units of that auction proven sold since its last sold line
--             (WC.Trade.Listings: a commodity's auction sells in parts, a line a part as seen), total
--             their price as the house's sold row gives it, else the listing's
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
--     "expired" or "unlisted"; WC.Trade.Gone(auction) is how one left, nil while it is up
--   WC.Trade.Bids(house) the player's bids as the house last listed them ({ at, rows }: ReadModel's;
--     asked as the house opens and after each bid taken, our files' query alone, never agent code's);
--     WC.Trade.OpenBids(who) -> { rows = { { auction, id, total, at, house, leading, over } }, total } from the record
-- What here acts at the house is the player's press and what asks it anything our own files', never
-- agent code, and that is asked once, at the bottom (Core's gate, Engine.lua): the models' presses
-- and T.Cancel do nothing outside a press of the player's (WC.Pressing, opened by WC.Press),
-- and the reads' asks refuse agent code (WC.AgentCode), whatever
-- table or name they were reached through. No list of names refuses them.
-- Whether a press may act now is one question beside each, asked by the page for its row and by the
-- press as its first line, so the two cannot disagree: WC.Trade.CanBuy(itemID, units, total, limit, auctionID),
-- CanPost(item, units, each, length, bid), CanCancel(auctionID) -> true | false, why in a word ("Not here",
-- "Busy", "Gold"...). One press of ours is out at the house at a time (a purchase sent, a post, a
-- cancel): the house's AUCTION_CANCELED answers a purchase and a cancel alike and its error whichever
-- press waits, so two out could not be told apart; while one is out every other answers "Busy". One still
-- out when the house opens again ends unknown there (purchase, post, cancel alike): the house's answers
-- name no press of ours, and an answer heard on a later visit could be one made in Blizzard's window. An
-- unknown end is said, and is never its press's failure (AH_PRESS_FAILED), for it may have gone through: a
-- purchase's and a post's record says it in their step line (unknown), the next full list what a cancel
-- left. The bus says AH_CANCEL as a cancel goes out and is answered; WC.Trade.Cancelling() is the cancel
-- out ({ auction, id, by }).

local T = WC.Trade -- begun by Coins.lua
-- Core's gate, taken at load (Engine.lua)
local pressing, agentCode = WC.Pressing, WC.AgentCode

local openHouse = WC.Market.Open
local cancel   -- out until its reply or a full list settles it; still out when the house opens again, it ends unknown
local trade, visit = {}, nil
local function activeVisit()
	if visit and openHouse() == visit.house and UnitGUID("player") == visit.character
		and not InCombatLockdown() and not agentCode() then return visit end
end
local posting -- the one post path (below)

local owned, ownedRead, revision = {}, nil, 0
local function invalidate(status)
	ownedRead = { status = status, house = openHouse(), complete = false, revision = revision,
		at = ownedRead and ownedRead.at, character = ownedRead and ownedRead.character }
end
local reads, onOwned
-- the house as every send here makes it: each recorded (HouseLog.lua)
local ah = WC.HouseLog.Wrap(C_AuctionHouse)
function T.AskOwned()
	if not openHouse() or agentCode() then return end
	invalidate("pending")
	reads.Owned()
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
	ah = ah, clock = GetTime, gold = GetMoney, name = name, coins = money, trade = trade, house = openHouse,
	players = pressing, agent = agentCode,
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
		-- a bid taken: the house's list of the player's bids asked again, a frame on
		if ev == "bid" then C_Timer.After(0, function() T.AskBids() end) end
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
function T.CancelPurchase(why) purchase.Cancel(why) end
-- whether a press may buy now (PurchaseModel's Can): total what it would spend, when known; auctionID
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

local function onBuyEvent(event, a, b)
	local ours = purchase.Event(event, a, b)
	if event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
		-- a listing seen this visit bought by Blizzard's window (ours is the purchase's own record)
		local l = reads.Unlist(a)
		if l and l.buyout and not ours and not find("bought", a) then
			note("bought", { id = l.id, units = 1, total = l.buyout, commodity = false, auction = a })
			WC.Send("AH_BOUGHT", l.id, 1, nil, openHouse())
		end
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

-- Reading the house ---------------------------------------------------------------
-- Our looks (one item's listings now) and browses, one query of ours at a time and only while the
-- house's throttle is ready (ReadModel.lua, where why). Agent code never calls them (Sandbox.lua); an
-- agent reads what they hold with WC.Trade.Live / LiveText, and asks for a look through the channel
-- (`wow-companion strip --look <id> ...`: the `look` message, below).
local function loaded(id, fn)
	if not C_Item.DoesItemExistByID(id) then return fn() end
	Item:CreateFromItemID(id):ContinueOnItemLoad(fn)
end
reads = WC.ReadModel.New({
	ah = ah, order = Enum.AuctionHouseSortOrder, agent = agentCode,
	canRead = function()
		return activeVisit() and not (trade.owner and (trade.owner.state == "asking" or trade.owner.waitReady))
	end,
	ownedUpdate = function(requested)
		if not activeVisit() then return end
		if not requested and not (ownedRead and (ownedRead.complete or ownedRead.status == "incomplete")) then return end
		invalidate("incomplete")
		local ok, why = pcall(onOwned)
		if not ok then WC.Say(tostring(why)) end
		WC.Send("AH_OWNED")
		return ownedRead.complete
	end,
	ownedFailed = function()
		invalidate("unavailable")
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
-- onDone(look, why); T.FreshItem(itemID, seconds) merges current batches, partial until complete.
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
-- list ends (PurchaseModel's BidEnds); the bus says AH_BIDS as a list is kept and again as it is noted.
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
function T.AskBids()
	local h = openHouse()
	if not h then return end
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
	reads.Bids(ids)
end
-- a list of the player's bids kept (ours asked, or Blizzard's own): what it names ended is noted
local function onBidsList()
	local h = openHouse()
	if not h then return end
	local list, b = reads.BidsRead(h), purchase.Pending()
	if not list or not list.full then return end
	if b and b.kind == "bid" and b.state == "sent" then
		for _, r in ipairs(list.rows) do
			if r.auctionID == b.auctionID and r.mine and r.id == b.id and r.bid == b.total then
				purchase.Event("AUCTION_HOUSE_PURCHASE_COMPLETED", b.auctionID)
			end
		end
	end
	local ends = WC.PurchaseModel.BidEnds(trades(), list, h)
	for _, e in ipairs(ends) do note("bidEnd", e) end
	if #ends > 0 then WC.Send("AH_BIDS") end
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

local pendingGear = {}
local function stock(info, commodity)
	if commodity then return end
	local rows, state = T.Listings()
	if not state.complete then return "Reading" end
	local price = WC.Use("price")
	local key = price and price.kind(info.hyperlink)
	if not key then return "Unknown version" end
	if pendingGear[state.house] and pendingGear[state.house][key] then return "One up already" end
	for _, a in ipairs(rows) do
		if a.status == "active" and a.id == info.itemID then
			local other = a.link and price.kind(a.link)
			if not other then return "Unknown version" end
			if other == key then return "One up already" end
		end
	end
end
posting = WC.PostModel.New({
	ah = ah, status = Enum.ItemCommodityStatus, find = inBags, stock = stock,
	recorded = function(id) return find("posted", id) end, coins = money, now = time, trade = trade, house = openHouse,
	players = pressing,
	open = activeVisit,
	looking = function(id, loc) return T.Looking(select(2, T.LookKey(id, loc))) end,
	gold = GetMoney,
	note = function(ev, t)
		if ev == "posted" then
			reads.Stale(t.id)
			if not posting.post.commodity then
				local h = t.house
				pendingGear[h] = pendingGear[h] or {}
				pendingGear[h][WC.Use("price").kind(t.link)] = t.auction
			end
		end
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
	owned = T.AskOwned,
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

-- Each auction's units sold, as far as the list proves them: its sold rows' units (sales whose money the
-- house still holds), and its post's units less those still listed, or less those a cancel took back
-- (posted = sold + listed + taken back). The record's sold lines rise to the most proven, a line each
-- rise: one line an auction kept a commodity's first part alone (Light Feather 73 of 200, 2026-12-08)
local function soldSince(seen)
	local had, gross = {}, {}
	for _, t in ipairs(trades()) do
		if t.ev == "sold" and seen[t.auction] then
			had[t.auction] = (had[t.auction] or 0) + t.units
			gross[t.auction] = (gross[t.auction] or 0) + t.total
		end
	end
	for auction, s in pairs(seen) do
		local p, c = find("posted", auction), find("cancelled", auction)
		local proven = s.sold
		if p and s.listed then proven = math.max(proven, p.units - s.listed) end
		if p and c then proven = math.max(proven, p.units - c.units) end
		local units = proven - (had[auction] or 0)
		if units > 0 then
			local total = proven == s.sold and s.soldTotal - (gross[auction] or 0) or units * (s.each or p.each)
			if total > 0 then note("sold", { auction = auction, id = s.id, units = units, total = total }) end
		end
	end
end

-- how: "cancelled" (the house's answer named it), "failed" (the listing left otherwise: sold, expired) or
-- "unknown" (nothing says what became of the press: never its failure, for it may have gone through)
local function finishCancel(how, why)
	local c = cancel
	cancel, trade.owner = nil, nil
	if how ~= "cancelled" then
		WC.Say(("Cancel of %s x%d: %s."):format(c.link or name(c.id), c.units, why))
		if how == "failed" then WC.Send("AH_PRESS_FAILED", c.by, why) end
	else
		note("cancelled", { auction = c.auction, id = c.id, units = c.units, total = c.total, cost = c.cost, by = c.by, house = c.house })
		WC.Send("AH_GONE", c.auction, c.id, "cancelled", c.by)
		reads.Stale(c.id)
		WC.Say(("Cancelled %s x%d (cost %s; the deposit is lost); it comes back by mail."):format(
			c.link or name(c.id), c.units, money(c.cost)))
	end
	WC.Send("AH_CANCEL")
end

function onOwned()
	local h = openHouse()
	if not h then return end
	if not C_AuctionHouse.HasFullOwnedAuctionResults() then return end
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
		local s = seen[a.auctionID] or { id = id, sold = 0, soldTotal = 0 }
		if s.id ~= id then return end
		seen[a.auctionID] = s
		if sold then
			s.sold, s.soldTotal = s.sold + units, s.soldTotal + total
		else
			active[a.auctionID], s.listed, s.each = row, units, row.each
		end
	end
	owned, revision = rows, revision + 1
	ownedRead = { status = n == 0 and "completed-empty" or "ready", complete = true,
		house = h, character = me(), at = time(), revision = revision }
	for key, aid in pairs(pendingGear[h] or {}) do
		if seen[aid] then pendingGear[h][key] = nil end
	end
	if cancel and not active[cancel.auction] then
		local s = seen[cancel.auction]
		if s and s.sold >= cancel.units then finishCancel("failed", "sold")
		else finishCancel("unknown", "gone; cancellation unconfirmed") end
	end
	soldSince(seen)
	local through = #trades()
	if h then
		local db = WowCompanionMarketDB
		db.listed = db.listed or {}
		db.listed[me()] = db.listed[me()] or {}
		local previous, up = db.listed[me()][h] or {}, {}
		for auction, a in pairs(active) do up[auction] = { id = a.id, units = a.units, through = through } end
		for auction, a in pairs(previous) do
			if not up[auction] and seen[auction] then
				WC.Send("AH_GONE", auction, a.id, "sold")
			elseif not up[auction] and not find("cancelled", auction) and not find("expired", auction) then
				note("unlisted", { auction = auction, id = a.id, units = a.units })
				WC.Send("AH_GONE", auction, a.id, "unlisted")
			end
		end
		db.listed[me()][h] = up
	end
	-- The owned list omits deposits. Only a post receipt for this exact auction can supply one.
	if next(active) then
		for _, r in ipairs(trades()) do
			local a = r.auction and active[r.auction]
			if a and r.ev == "posted" and r.house == h and r.id == a.id then a.deposit = r.deposit end
		end
	end
end

-- whether a press may cancel that listing now: true, nil, the listing, its cost | false, why. The
-- listing is its active row (a commodity's auction sold in part is also its sold rows, under one ID)
function T.CanCancel(auctionID)
	if not activeVisit() then return false, "Not here" end
	if trade.owner or not ah.IsThrottledMessageSystemReady() then return false, "Busy" end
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
local GONE = { sold = true, cancelled = true, expired = true, unlisted = true }
function T.Gone(auction)
	local record = trades()
	for i = #record, 1, -1 do
		local t = record[i]
		if t.auction == auction and GONE[t.ev] then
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
	if not ok then
		WC.Say(("Cancel: %s."):format(why))
		if not FOR_NOW[why] then WC.Send("AH_PRESS_FAILED", by, why) end
		return
	end
	cancel = { auction = auctionID, id = a.id, link = a.link, units = a.units, total = a.total,
		cost = cost, by = by, house = openHouse() }
	trade.owner = cancel
	ah.CancelAuction(auctionID)
	T.AskOwned()
	WC.Send("AH_CANCEL")
end

local function onExpired(auctionID)
	if cancel and cancel.auction == auctionID then finishCancel("failed", "expired") end
	local p = find("posted", auctionID)
	if p and not find("expired", auctionID) then
		note("expired", { auction = auctionID, id = p.id, units = p.units })
		WC.Send("AH_GONE", auctionID, p.id, "expired")
	end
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
WC.Market.OnOwnTrades(T.Mine)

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
-- whether a press of that post would do anything now (PostModel's Can)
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
-- the house takes a message now (its throttle: not ready for under a second after each message,
-- PostModel.lua): what a post's held press waits on before it may be let go
function T.Ready() return activeVisit() and C_AuctionHouse.IsThrottledMessageSystemReady() end
function T.Posted() return posting.last end
function T.PostRefusal() return posting.refusal end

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
	if event == "PLAYER_REGEN_DISABLED" or event == "AUCTION_HOUSE_SHOW" then
		purchase.Cancel("visit interrupted")
		posting.Withdraw()
	end
	posting.Event(event, a, b)
	if event == "UI_ERROR_MESSAGE" or event == "CHAT_MSG_SYSTEM" then return end
	if event == "AUCTION_HOUSE_SHOW" then
		-- an act still out from the last visit ends unknown: an answer heard now names no press of ours
		-- (one in Blizzard's own window draws the same events)
		purchase.Event(event)
		if cancel then finishCancel("unknown", "the house never answered; see your listings") end
		visit = { house = openHouse(), character = UnitGUID("player") }
		reads.Event(event)
		owned, ownedRead = {}, nil
		T.AskOwned()
		T.AskBids()
	elseif event == "AUCTION_HOUSE_CLOSED" then
		visit = nil
		purchase.Event("AUCTION_HOUSE_CLOSED")
		reads.Event(event)
	elseif event == "PLAYER_LOGIN" or event == "PLAYER_MONEY" then
		-- each character's gold at every change, read from another character and on the PC;
		-- GetMoney() at PLAYER_LOGOUT answered 0 for every character (2026-12-02)
		WowCompanionMarketDB.gold = WowCompanionMarketDB.gold or {}
		WowCompanionMarketDB.gold[me()] = GetMoney()
	elseif event == "BID_ADDED" or event == "AUCTION_HOUSE_SHOW_NOTIFICATION" and
		Enum.AuctionHouseNotification and a == Enum.AuctionHouseNotification.BidPlaced then
		T.AskBids()
	elseif event == "AUCTION_HOUSE_SHOW_ERROR" then
		-- The error has no request ID. It can refer to an unrelated query.
		if cancel then T.AskOwned() end
	elseif event == "AUCTION_CANCELED" then
		if cancel then
			if a == cancel.auction then finishCancel("cancelled") end
			T.AskOwned()
		end
	elseif event == "AUCTION_HOUSE_AUCTIONS_EXPIRED" then
		onExpired(a)
	else
		onBuyEvent(event, a, b)
		reads.Event(event, a)
		if event == "BIDS_UPDATED" then onBidsList() end
	end
end)

-- A keyboard press can act only on its own quote. Market alone listens for the answer.
if SimpleControllerKeyboard then
	local press = WC.Press
	refreshKeyboard = SimpleControllerKeyboard.SetBuyer({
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
			if purchase.Pending() == quote then purchase.Cancel("keyboard closed") end
		end,
	})
end
