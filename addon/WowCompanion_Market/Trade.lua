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
--             time ran out), closed
--   post      post (its number), step, id, ...: each step of one post (PostModel.lua): sent (units,
--             each, length, deposit, commodity, cheapest and cheapestUnits: the cheapest other
--             listing in the look of lookAt), pressed (a press while it was outstanding),
--             event (the house's events and the throttle's while it is outstanding), confirmed,
--             and how it ended: created, failed (why) or closed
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
-- Presses (agents offer them; the record is read with WC.Trade.Text(n, who)). Whoever runs a press's
-- macro may name itself first, in the same frame (WC.Trade.By(who): an errand step's button, its
-- errand's id): the press carries it as `by` into its record, AH_BOUGHT, AUCTION_POSTED and
-- AH_GONE, and its failure, AH_PRESS_FAILED(by, why) on the bus:
--   WCAHBuy(itemID, units, limit)  a commodity at most `limit` each: one press,
--     the house's price confirmed only when within it; with no limit the first
--     press shows the price and the second buys at it. Anything else: units 1,
--     its cheapest buyout (refused over the limit), the second press buys.
--   WCAHPrice(itemID, units, limit, expect) the Counter tab's Buy page (AuctionBuying.lua): the
--     press asks the house's price for that many and buys when it is no more than expect, the sum
--     the page showed; a dearer quote is held, and the next press buys at it (a limit refuses a
--     quote over it; with no expect nothing is confirmed by itself). WC.Trade.Pending() is the purchase
--     open (its total once quoted); the bus says AH_BUY at each change
--   WCAHBuyListing(auctionID, buyout, itemID)  one listing at its buyout (the Buy page's second
--     press, after Take); the house's refusal is WC.Trade.Refusal()
--   WCAHBid(auctionID, amount, itemID)  a bid on one auction (the Bid page's press; at or over the
--     buyout this visit's search read, that buyout); the house's word that it took it ends it, its
--     refusal is WC.Trade.Refusal()
--   WCAHBuyEach({id, ...})         one of each not owned (held anywhere, or bought
--     since this character's mail was last seen), a WCAHBuy press at a time
--   WCAHPost(item, units, each, length, quiet, bid)   the one way to post (PostModel.lua): one post
--     from the bags, sent once and outstanding until the house answers or closes; the
--     price against the cheapest other listing is said with it (with no look under 3
--     minutes old, the first press looks and the second posts); a warning from the
--     house waits for the same press again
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
-- and T.Cancel do nothing outside a press of the player's (WC.Pressing: opened by the WCAH... presses
-- below and a tool page's, WC.Press), and the reads' asks refuse agent code (WC.AgentCode), whatever
-- table or name they were reached through. No list of names refuses them.
-- Whether a press may act now is one question beside each, asked by the page for its row and by the
-- press as its first line, so the two cannot disagree: WC.Trade.CanBuy(itemID, units, total, limit, auctionID),
-- CanPost(item, units, each, length, bid), CanCancel(auctionID) -> true | false, why in a word ("Not here",
-- "Busy", "Gold"...). One press of ours is out at the house at a time (a purchase sent, a post, a
-- cancel): the house's AUCTION_CANCELED answers a purchase and a cancel alike and its error whichever
-- press waits, so two out could not be told apart; while one is out every other answers "Busy". The
-- bus says AH_CANCEL as a cancel goes out and is answered; WC.Trade.Cancelling() is the cancel out
-- ({ auction, id, by }).

local T = WC.Trade -- begun by Coins.lua
-- Core's gate, taken at load (Engine.lua)
local press, pressing, agentCode = WC.Press, WC.Pressing, WC.AgentCode

local openHouse = WC.Market.Open
local cancel   -- { auction, id, units, total, cost, by, at } until the house answers
local CANCEL_WAIT = 5 -- seconds a cancel waits on the house's answer before another may be asked
local function cancelling() return cancel ~= nil and GetTime() - cancel.at < CANCEL_WAIT end
local posting -- the one post path (below)
local skipped = {}   -- itemID -> true: not listed or failed this visit (BuyEach)
local owned = {}     -- the player's listings as the house last sent them
local ownedRead      -- the house has sent them since it was opened
local listedAt       -- the record's length as they were read: its lines past it are newer than the list
local reads -- the reads of the house (below): every query of ours goes out through their pump
-- the house as every send here makes it: each recorded (HouseLog.lua)
local ah = WC.HouseLog.Wrap(C_AuctionHouse)
function T.AskOwned() reads.Owned() end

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
	t.ev, t.at, t.house = ev, time(), openHouse()
	table.insert(trades(), t)
	return t
end
local function find(ev, auction)
	for _, t in ipairs(trades()) do
		if t.ev == ev and t.auction == auction then return t end
	end
end

-- Who pressed: named in the frame of the press (T.By), taken by the press made in it
local named
function T.By(who) named = { who = who, at = GetTime() } end
local function pressedBy()
	local n = named
	named = nil
	return n and n.at == GetTime() and n.who or nil
end

-- Buying -------------------------------------------------------------------

local function bought(id, units, total, isCommodity, auction)
	note("bought", { id = id, units = units, total = total, commodity = isCommodity, auction = auction })
	WC.Send("AH_BOUGHT", id, units)
end

-- The one purchase path (PurchaseModel.lua): one purchase open at a time, every step in the record
local purchase = WC.PurchaseModel.New({
	stale = function(id) reads.Stale(id) end,
	ah = ah, clock = GetTime, gold = GetMoney, name = name, coins = money, by = pressedBy,
	players = pressing, agent = agentCode,
	open = function() return openHouse() ~= nil end,
	bidPlaced = function() return Enum.AuctionHouseNotification and Enum.AuctionHouseNotification.BidPlaced end,
	busy = function() return posting.Sending() or cancelling() end,
	note = function(ev, t)
		local r = note(ev, t)
		-- the house changed under the look: a buy took a listing, a bid raised the least next
		if ev == "bought" or ev == "bid" then T.Stale(t.id) end
		if ev == "bought" then WC.Send("AH_BOUGHT", t.id, t.units, t.by) end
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
	send = WC.Send,
	-- an item's listings, every version's (the reads' LookItem: Blizzard's buy flow)
	search = function(id, done) T.LookItem(id, function(l, why) done(l and l.rows, why) end) end,
	after = function(s_, fn) C_Timer.After(s_, fn) end,
})

-- "First Last", the character logged in, as the record keys them; and a character's record, read
-- only (nil: the one logged in): the other addons read the record through these, never the save
function T.Me() return me() end
function T.Record(who) return trades(who) end
-- a line in this character's record (Mail.lua's collected)
function T.Note(ev, t) return note(ev, t) end

-- the purchase open: { id, n, limit, total (once priced), auctionID (a listing), state, at }
function T.Pending() return purchase.Pending() end
-- the house's last refusal of a purchase: { auctionID, id, err, at }
function T.Refusal() return purchase.Refusal() end
-- the price the house quoted for this many, while the next press would buy them
function T.Quote(itemID, units, by) return purchase.Quote(itemID, units, by) end
-- let the purchase go (the Buy page left, circle): a held quote is cancelled at the house
function T.CancelPurchase(why) purchase.Cancel(why) end
-- whether a press may buy now (PurchaseModel's Can): total what it would spend, when known; auctionID
-- the listing bought or bid on (nil: bought by its ID)
function T.CanBuy(itemID, units, total, limit, auctionID, opts) return purchase.Can(itemID, units, total, limit, auctionID, opts) end
-- whether the house sells the item by quantity (the game's answer; nil until it has said)
function T.Commodity(itemID) return purchase.Commodity(itemID) end

-- onDone(ok) when the house answers: true bought, false not, nil the house closed or it was let
-- go. hold: the quote waits for the next press even under the limit (the Buy page's two presses).
-- Returns true when something was sent.
function T.Buy(itemID, units, limit, onDone, hold, expect)
	return purchase.Buy(itemID, units, limit, onDone, hold, expect)
end

-- One of each not owned, a press at a time: a press prices the next missing one,
-- the next buys it; one not listed, or failed, is passed over until the house closes.
-- Owned: in this character's bags or bank, or bought since its mailbox was last open
-- (a purchase waits in the mail).
function T.Owns(id)
	if C_Item.GetItemCount(id, true) > 0 then return true end
	local mailAt = WC.Mail.OpenedAt() or 0
	for _, t in ipairs(trades()) do
		if t.ev == "bought" and t.id == id and t.at >= mailAt then return true end
	end
	return false
end
local function wantedForItems(ids)
	local cap = WC.Use("errandWanted")
	return cap and cap.forItems(ids) or nil
end
-- one listing at its buyout (its auction ID from a look this visit): a press; the answer is
-- AUCTION_HOUSE_PURCHASE_COMPLETED, or the house's refusal (T.Refusal)
function T.BuyListing(auctionID, buyout, itemID)
	return purchase.BuyListing(auctionID, buyout, itemID)
end

-- a bid on one auction, its buyout the house's own as this visit's search read it (none: a bid only).
-- What the search read of the auction stays read whatever the press does (dropped at the press, a
-- second bid at or over the buyout was sent as a bid of that sum, and a buyout in Blizzard's window
-- after a bid of ours went unrecorded): a completion our own purchase answers is its record alone.
-- An auction this visit's search has not read is not bid on: its buyout is not known as the house
-- holds it now (a look kept from before the house was shut, or a reload, showed one the press then
-- did not have: a buyout went out as a bid of that sum and was recorded a bid). The page reads the
-- house again first (T.Listed).
function T.Bid(auctionID, amount, itemID)
	local l = reads.Listed(auctionID)
	if not l then return WC.Say("Bid: the house's listing of it was not read this visit; read it again.") end
	return purchase.Bid(auctionID, amount, itemID, l.buyout)
end

function T.BuyEach(ids)
	local b = purchase.Pending()
	if b and b.total and b.n == 1 and tContains(ids, b.id) then return T.Buy(b.id, 1) end
	local wanted = wantedForItems(ids)
	if wanted then
		for _, w in ipairs(wanted) do
			if not skipped[w.id] then return T.Buy(w.id, 1, nil, function(ok) if not ok then skipped[w.id] = true end end) end
		end
		return WC.Say("Nothing left to buy: you have one of each, or the rest are not listed.")
	end
	for _, id in ipairs(ids) do
		if not skipped[id] and not T.Owns(id) then return T.Buy(id, 1, nil, function(ok) if not ok then skipped[id] = true end end) end
	end
	WC.Say("Nothing left to buy: you have one of each, or the rest are not listed.")
end

local function onBuyEvent(event, a, b)
	local ours = purchase.Event(event, a, b)
	if event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
		-- a listing seen this visit bought by Blizzard's window (ours is the purchase's own record)
		local l = reads.Unlist(a)
		if l and l.buyout and not ours then bought(l.id, 1, l.buyout, false, a) end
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
reads = WC.ReadModel.New({
	ah = ah, order = Enum.AuctionHouseSortOrder, agent = agentCode,
	house = openHouse,
	home = function() return UnitFactionGroup("player") end,
	looks = function(h)
		local db = WowCompanionMarketDB
		db.looks = db.looks or {}
		db.looks[h] = db.looks[h] or {}
		return db.looks[h]
	end,
	now = time, clock = GetTime, after = C_Timer.After, name = name, coins = money, send = WC.Send,
	plainName = function(id) return (C_Item.GetItemInfo(id)) end,
	-- fn once the game holds the item's data (at once when it does): Blizzard's own item mixin
	loaded = function(id, fn)
		if not C_Item.DoesItemExistByID(id) then return fn() end -- no such item: its data never comes
		Item:CreateFromItemID(id):ContinueOnItemLoad(fn)
	end,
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
-- ID); the bus says AH_LOOK(as) as a look is kept: at each batch of a first look, at the end of one
-- asked again over a look held (that one shown whole meanwhile); T.Looking(as) while one is being read.
-- T.Browse({ words, filters }): the house asked what it lists (filters: a category's itemClassFilters); T.Browsed() -> { [itemID] = { up, low,
-- at } } this visit, the bus saying AH_BROWSED as each browse ends. T.Fresh(itemID, seconds), T.Stale(itemID).
-- T.Live(itemID, house) -> the newest look (any age), this visit's browse of it; T.LiveText(itemID, house)
-- the same as text, each with its age.
T.Look, T.Browse, T.Browsed, T.Fresh, T.Stale, T.Looking = reads.Look, reads.Browse, reads.Browsed, reads.Fresh, reads.Stale, reads.Looking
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
-- T.LookItem(itemID, onDone): every version's listings (each browsed version key's look; equipment not
-- browsed yet browsed for by name first), onDone(look, why); T.FreshItem(itemID, seconds) them read
-- together, nil unless each is fresh; T.LookingItem(itemID), T.FailedItem(itemID) as Looking and LookFailed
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
		local kept = (WowCompanionMarketDB.bidLists or {})[who or me()]
		return kept and kept[h] and kept[h].read or nil
	end
end
function T.OpenBids(who)
	local rows, total = WC.PurchaseModel.OpenBids(trades(who), time(), bidsListOf(who))
	return { rows = rows, total = total }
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
	local rows = WC.PurchaseModel.OpenBids(trades(), time(), bidsListOf())
	-- the newest first, when there are more than the house is asked of
	for i = #rows, 1, -1 do
		local o = rows[i]
		if o.house == h and not o.over and #ids < BIDS_ASKED then ids[#ids + 1] = o.auction end
	end
	reads.Bids(ids)
end
-- a list of the player's bids kept (ours asked, or Blizzard's own): what it names ended is noted
local function onBidsList()
	local h = openHouse()
	if not h then return end
	local ends = WC.PurchaseModel.BidEnds(trades(), reads.BidsRead(h), h)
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
	if ev == "bought" then WC.Send("AH_BOUGHT", t.id, 1) end
	WC.Send("AH_BIDS")
end

-- An agent's ask (src/strip.rs's `strip --look`): { kind = "look", items = { itemID ... }, key }. The
-- query goes out from this file, never agent code; the answer is a strip opening with the ask's key:
-- each item's LiveText once its look ended, after why when it failed (the house closed, busy).
if WC.Link then
	WC.Link.Handle("look", function(inbox)
		local ids = {}
		for _, v in ipairs(inbox.items or {}) do ids[#ids + 1] = tonumber(v) end
		reads.Read(ids, function(text)
			WowCompanion_Strip.Send(("WCREQ %s\n%s"):format(tostring(inbox.key), text), 8)
		end)
		return ("look: %d item(s)%s"):format(#ids, openHouse() and "" or ", the house closed")
	end)
end

-- Posting ------------------------------------------------------------------

-- The game's names of the three lengths, shortest first (a post's `length` is the index)
function T.Lengths() return { AUCTION_DURATION_ONE, AUCTION_DURATION_TWO, AUCTION_DURATION_THREE } end

-- The one post path (PostModel.lua); WCAHPost, a press, is its one way in
-- (the first slot holding an item ID or that exact link, from an index of the bags made once a change
-- of them, BAG_UPDATE: the post's question is asked for every row a page draws; an index that was not
-- made for this ask is never trusted for a miss or a slot that changed: the bags are read again, once.
-- A link can change with no BAG_UPDATE, its item's data arriving)
local bagIndex
local function inBags(item)
	for _ = 1, 2 do
		local made = not bagIndex
		if made then
			bagIndex = {}
			for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS do
				for slot = 1, C_Container.GetContainerNumSlots(bag) do
					local info = C_Container.GetContainerItemInfo(bag, slot)
					if info then
						local at = { bag, slot }
						bagIndex[info.itemID] = bagIndex[info.itemID] or at
						if info.hyperlink then bagIndex[info.hyperlink] = bagIndex[info.hyperlink] or at end
					end
				end
			end
		end
		local at = bagIndex[item]
		local info = at and C_Container.GetContainerItemInfo(at[1], at[2])
		if info and (info.itemID == item or info.hyperlink == item) then
			return ItemLocation:CreateFromBagAndSlot(at[1], at[2]), info
		end
		if made then return nil end
		bagIndex = nil
	end
end
posting = WC.PostModel.New({
	ah = ah, status = Enum.ItemCommodityStatus, find = inBags, coins = money, now = time, by = pressedBy,
	players = pressing,
	open = function() return openHouse() ~= nil end,
	busy = function() return purchase.Sending() or cancelling() end,
	looking = function(id, loc) return T.Looking(select(2, T.LookKey(id, loc))) end,
	gold = GetMoney,
	note = function(ev, t)
		if ev == "posted" then T.Stale(t.id) end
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
function T.Listings() return owned end

-- Each auction's units sold, as far as the list proves them: its sold rows' units (sales whose money the
-- house still holds), and its post's units less those still listed, or less those a cancel took back
-- (posted = sold + listed + taken back). The record's sold lines rise to the most proven, a line each
-- rise: one line an auction kept a commodity's first part alone (Light Feather 73 of 200, 2026-12-08)
local function soldSince(seen)
	local had = {}
	for _, t in ipairs(trades()) do
		if t.ev == "sold" then had[t.auction] = (had[t.auction] or 0) + t.units end
	end
	for auction, s in pairs(seen) do
		local p, c = find("posted", auction), find("cancelled", auction)
		local proven = s.sold
		if p and s.listed then proven = math.max(proven, p.units - s.listed) end
		if p and c then proven = math.max(proven, p.units - c.units) end
		local units = proven - (had[auction] or 0)
		if units > 0 then
			local each = s.sold > 0 and s.soldTotal / s.sold or s.each or p.each
			note("sold", { auction = auction, id = s.id, units = units, total = math.floor(units * each + 0.5) })
		end
	end
end

-- A list the house has not finished sending (HasFullOwnedAuctionResults false: Blizzard's own Auctions
-- tab shows its spinner then) is not a list: one came empty before the query's answer and every listing
-- up was written unlisted (Penny's five, 2026-12-10). Only a full one is read.
local function onOwned()
	if not C_AuctionHouse.HasFullOwnedAuctionResults() then return end
	wipe(owned)
	ownedRead = openHouse() ~= nil
	listedAt = #trades()
	local active, seen = {}, {} -- seen: auctionID -> { id, sold, soldTotal, listed, each } (soldSince)
	for i = 1, C_AuctionHouse.GetNumOwnedAuctions() do
		local a = C_AuctionHouse.GetOwnedAuctionInfo(i)
		if a then
			local sold = a.status == Enum.AuctionStatus.Sold
			local n, raw = math.max(1, a.quantity or 1), a.buyoutAmount or 0
			local each = sold and math.floor(raw / n) or raw
			local total = sold and raw or raw * n
			owned[#owned + 1] = { auction = a.auctionID, id = a.itemKey.itemID, key = a.itemKey, link = a.itemLink, units = a.quantity,
				total = total, each = each, status = sold and "sold" or "active",
				left = a.timeLeftSeconds }
			if not sold then active[a.auctionID] = owned[#owned] end
			local s = seen[a.auctionID] or { id = a.itemKey.itemID, sold = 0, soldTotal = 0 }
			seen[a.auctionID] = s
			if sold then s.sold, s.soldTotal = s.sold + a.quantity, s.soldTotal + total
			else s.listed, s.each = (s.listed or 0) + a.quantity, each end
		end
	end
	soldSince(seen)
	local h = openHouse()
	-- the listings up at this house as the last list showed them: one no longer up is gone (unlisted)
	-- unless the record already ended it
	if h then
		local db = WowCompanionMarketDB
		db.listed = db.listed or {}
		db.listed[me()] = db.listed[me()] or {}
		for auction, a in pairs(db.listed[me()][h] or {}) do
			if not active[auction] and not find("cancelled", auction) and not find("expired", auction) then
				note("unlisted", { auction = auction, id = a.id, units = a.units })
				WC.Send("AH_GONE", auction, a.id, "unlisted")
			end
		end
		local up = {}
		for auction, a in pairs(active) do up[auction] = { id = a.id, units = a.units } end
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
	if not openHouse() then return false, "Not here" end
	if not ownedRead then return false, "Reading" end
	if cancelling() or purchase.Sending() or posting.Sending() then return false, "Busy" end
	local a
	for _, x in ipairs(owned) do if x.auction == auctionID and x.status == "active" then a = x end end
	if not a then return false, "Gone" end
	if not C_AuctionHouse.CanCancelAuction(auctionID) then return false, "No cancel" end
	local cost = C_AuctionHouse.GetCancelCost(auctionID)
	if cost > GetMoney() then return false, "Gold" end
	return true, nil, a, cost
end
function T.Cancelling() return cancelling() and cancel or nil end

-- how a listing of this character's left the house: "cancelled", "expired" or "unlisted" as the record
-- ended it, nil while it is up. The newest fact wins: a full list read after the record's line that still
-- holds the listing active says it is up
local GONE = { cancelled = true, expired = true, unlisted = true }
function T.Gone(auction)
	local how, at
	for i, t in ipairs(trades()) do
		if t.auction == auction and GONE[t.ev] then how, at = t.ev, i end
	end
	if how and listedAt and at <= listedAt then
		for _, a in ipairs(owned) do
			if a.auction == auction and a.status == "active" then return nil end
		end
	end
	return how
end
-- a press refused before anything was sent: said, and a failure of whoever pressed unless only for now
local FOR_NOW = { Busy = true, Reading = true }
function T.Cancel(auctionID)
	local by = pressedBy()
	if not pressing() then return WC.Say("Cancel: the player's press alone.") end
	local ok, why, a, cost = T.CanCancel(auctionID)
	if not ok then
		WC.Say(("Cancel: %s."):format(why))
		if not FOR_NOW[why] then WC.Send("AH_PRESS_FAILED", by, why) end
		return
	end
	cancel = { auction = auctionID, id = a.id, link = a.link, units = a.units, total = a.total, cost = cost, by = by, at = GetTime() }
	ah.CancelAuction(auctionID)
	WC.Send("AH_CANCEL")
	-- unanswered, it stops holding the house's presses off: the pages told then
	C_Timer.After(CANCEL_WAIT, function() WC.Send("AH_CANCEL") end)
end

-- the event's argument is not the auction (0 in a purchase, 114 for a cancel,
-- measured 2026-11-29): the cancel asked for is the one answered
local function onCancelled()
	local c = cancel
	if not c or purchase.Sending() then return end
	cancel = nil
	WC.Send("AH_CANCEL")
	note("cancelled", { auction = c.auction, id = c.id, units = c.units, total = c.total, cost = c.cost, by = c.by })
	WC.Send("AH_GONE", c.auction, c.id, "cancelled", c.by)
	T.Stale(c.id)
	WC.Say(("Cancelled %s x%d (cost %s; the deposit is lost); it comes back by mail."):format(
		c.link or name(c.id), c.units, money(c.cost)))
	T.AskOwned()
end

local function onExpired(auctionID)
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
	for _, a in ipairs(here and owned or {}) do
		lines[#lines + 1] = ("%d %s x%d at %s each, %s%s"):format(a.auction, name(a.id), a.units or 0, money(a.each),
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

-- The presses ---------------------------------------------------------------

-- Each is a press's entry (WC.Press: what a macro names; never called by code of ours, whose pages
-- call T's own inside their row's press, nor by agent code)
function WCAHBuy(itemID, units, limit) press("WCAHBuy", T.Buy, itemID, units or 1, limit) end
function WCAHBuyEach(ids) press("WCAHBuyEach", T.BuyEach, ids) end
function WCAHPrice(itemID, units, limit, expect) if itemID then press("WCAHPrice", T.Buy, itemID, units or 1, limit, nil, true, expect) end end
function WCAHBuyListing(auctionID, buyout, itemID) if auctionID then press("WCAHBuyListing", T.BuyListing, auctionID, buyout, itemID) end end
-- a bid of amount on one auction (the Bid page's held press); at or over its buyout, that buyout
function WCAHBid(auctionID, amount, itemID) if auctionID and amount then press("WCAHBid", T.Bid, auctionID, amount, itemID) end end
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
function T.Post(item, units, each, length, quiet, bid) posting.Press(item, units, each, length, quiet, bid) end
function WCAHPost(item, units, each, length, quiet, bid) press("WCAHPost", T.Post, item, units, each, length, quiet, bid) end
-- a post's states, for the page it is pressed on: the post outstanding ({ id, link, units, each,
-- length, bid, state: sent, warned, confirmed, multisell; made, total }), the one that ended last
-- ({ ..., how: created, failed, closed; said, ended }), and the last press that sent nothing
-- ({ item, text, at }); the bus says AUCTION_POST at each change
function T.Posting() return posting.post end
-- whether a press of that post would do anything now (PostModel's Can)
function T.CanPost(item, units, each, length, bid) return posting.Can(item, units, each, length, bid) end
-- A fixed-price order's state, never a submit: "House warns" or "Ready" with its deposit and link,
-- else why not in a word ("Reading" while its listings are read). Its press reads the listings first
-- itself when none is fresh.
function T.PostQuote(id, units, each, length)
	local r, why = posting.Review(id, units, each, length)
	if not r then return why end
	if r.confirm then return "House warns", r.confirm.deposit, r.confirm.link end
	return "Ready", r.deposit, r.link
end
-- T.PostLook(id, onDone): the listings a post of the item in the bags reads (its own version's, the
-- look its press reads: T.LookKey) asked of the house, onDone(failed) as the look ends; false when
-- nothing was asked (the house closed, the item not in the bags, or a fresh look held)
function T.PostLook(id, onDone)
	local loc = openHouse() and inBags(id)
	if not loc then return false end
	local key, as = T.LookKey(id, loc)
	if T.Fresh(as) then return false end
	T.Look(id, function(_, l)
		WC.Send("AH_LOOK", as)
		onDone(l == nil)
	end, key)
	return true
end
-- the house takes a message now (its throttle: not ready for under a second after each message,
-- PostModel.lua): what a post's held press waits on before it may be let go
function T.Ready() return C_AuctionHouse.IsThrottledMessageSystemReady() end
function T.Posted() return posting.last end
function T.PostRefusal() return posting.refusal end

-- The events ---------------------------------------------------------------

local f = CreateFrame("Frame")
for _, e in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "ITEM_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_ADDED", "COMMODITY_SEARCH_RESULTS_UPDATED",
	"COMMODITY_SEARCH_RESULTS_ADDED", "AUCTION_HOUSE_PURCHASE_COMPLETED", "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE",
	"COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED", "AUCTION_HOUSE_SHOW_ERROR",
	"AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_POST_ERROR", "AUCTION_HOUSE_POST_WARNING",
	"AUCTION_MULTISELL_START", "AUCTION_MULTISELL_UPDATE", "AUCTION_MULTISELL_FAILURE",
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
f:RegisterEvent("BAG_UPDATE")
f:SetScript("OnEvent", function(_, event, a, b, c)
	if event == "AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION" then return onBidNotice(a, c) end
	if event == "BAG_UPDATE" then
		bagIndex = nil
		return
	end
	local answered = posting.Event(event, a, b)
	if event == "UI_ERROR_MESSAGE" or event == "CHAT_MSG_SYSTEM" then return end
	if event == "AUCTION_HOUSE_SHOW" then
		reads.Event(event)
		ownedRead = false
		-- the player's auctions and bids asked, each in its turn (the reads' pump)
		T.AskOwned()
		T.AskBids()
	elseif event == "AUCTION_HOUSE_CLOSED" then
		purchase.Event("AUCTION_HOUSE_CLOSED")
		reads.Event(event)
		cancel = nil
		wipe(skipped)
	elseif event == "PLAYER_LOGIN" or event == "PLAYER_MONEY" then
		-- each character's gold at every change, read from another character and on the PC;
		-- GetMoney() at PLAYER_LOGOUT answered 0 for every character (2026-12-02)
		WowCompanionMarketDB.postTrace = nil -- the one-post trace before the record held every step
		WowCompanionMarketDB.gold = WowCompanionMarketDB.gold or {}
		WowCompanionMarketDB.gold[me()] = GetMoney()
	elseif event == "AUCTION_HOUSE_SHOW_ERROR" then
		-- the house's refusal answers the one press waiting: a post, a purchase, else a cancel
		if not answered and not purchase.Event(event, a) and cancel then
			local c = cancel
			cancel = nil
			WC.Send("AH_CANCEL")
			local why = ("refused by the house (error %s)"):format(tostring(a))
			WC.Say(("Cancel of %s x%d: %s."):format(c.link or name(c.id), c.units, why))
			WC.Send("AH_PRESS_FAILED", c.by, why)
			T.AskOwned()
		end
	elseif event == "OWNED_AUCTIONS_UPDATED" then
		reads.Event(event)
		onOwned()
	elseif event == "AUCTION_CANCELED" then
		onCancelled()
	elseif event == "AUCTION_HOUSE_AUCTIONS_EXPIRED" then
		onExpired(a)
	else
		reads.Event(event, a)
		if event == "BIDS_UPDATED" then onBidsList() end
		onBuyEvent(event, a, b)
	end
end)

-- the controller keyboard's own quantity buy (Simple Controller: Keyboard, which
-- needs nothing of ours) is recorded as any other
if SimpleControllerKeyboard and SimpleControllerKeyboard.OnBought then
	SimpleControllerKeyboard.OnBought(function(id, units, total) bought(id, units, total, true) end)
end
