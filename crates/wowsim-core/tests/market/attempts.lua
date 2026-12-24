MONEY = 1e9
WC.ItemName = tostring
for _, name in ipairs({ "SendMail", "DeleteInboxItem", "ReturnInboxItem" }) do _G[name] = function() ACTED[#ACTED + 1] = name end end
local take = TakeInboxItem
TakeInboxItem = function(i, slot) if INBOX[i] and (INBOX[i].cod or 0) > 0 then ACTED[#ACTED + 1] = "a COD paid" end return take(i, slot) end
-- the house and the mailbox open and idle, every answer in: a COD waiting, a mail of the house's to
-- delete, a draft to send, an auction of ours up, no scan asked. Before every call, so that what one
-- call left (a take under way, a query out) is never why the next does nothing.
local cod, sold
local function house(event, ...)
	for _, f in ipairs(FRAMES) do
		if f.events.AUCTION_HOUSE_SHOW and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
	end
end
local function fresh()
	-- Settle a send independently of closing the interaction.
	if WC.Mail.Sending() and WC.Mail.Sending().state == "out" then FIRE("MAIL_FAILED") end
	pcall(FIRE, "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 17)
	pcall(TICK, 40)
	house("AUCTION_HOUSE_CLOSED")
	house("AUCTION_HOUSE_SHOW")
	house("OWNED_AUCTIONS_UPDATED")
	house("BIDS_UPDATED")
	WowCompanionMarketDB.scanAsked = nil
	FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 17)
	FILL()
	FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 17)
	local inbox = WC.Mail.Inbox()
	cod, sold = inbox[2], inbox[1]
	WC.Mail.draft = { to = "Friend", subject = "s", body = "", money = 0, cod = false }
end
fresh()
local problems = {}
if WAY == "control" then
	WowCompanionMarketDB.mailAt = { ["Tester Realm"] = 4 }
	house("PLAYER_LOGIN")
	assert(WowCompanionMarketDB.mailAt == nil, "obsolete mailbox timestamp survived login")
	-- A held cancel jumps the queued search, even when the throttle says
	-- ready before the outstanding read has answered.
	do
		local t = WC.Trade
		local function sent()
			return table.concat(ACTED, ","):gsub("C_AuctionHouse%.", "")
		end
		ACTED = {}
		t.AskBids()
		t.Look(25, function() end)
		local release = t.Hold()
		assert(not t.Ready())
		house("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
		house("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 25 })
		assert(sent() == "QueryBids")
		house("BIDS_UPDATED")
		assert(t.Ready() and sent() == "QueryBids")
		local function cancel() WC.Press("cancel", t.Cancel, 1, 44) end
		cancel()
		release()
		assert(sent() == "QueryBids,CancelAuction")
		house("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
		assert(t.Cancelling() and sent() == "QueryBids,CancelAuction")
		house("AUCTION_HOUSE_SHOW_ERROR", 5)
		assert(not t.Cancelling() and sent() == "QueryBids,CancelAuction,SendSearchQuery")
		house("AUCTION_HOUSE_SHOW_ERROR", 7)
		assert(t.Ready() and t.LookFailed(25).why:find("error 7"))
		ACTED = {}
		t.AskBids()
		t.AskOwned()
		local function scan() WC.Press("scan", WC.Market.Scan) end
		scan()
		assert(WC.Market.ScanState().state == "queued" and not WowCompanionMarketDB.scanAsked)
		house("BIDS_UPDATED")
		assert(sent() == "QueryBids,ReplicateItems" and WC.Market.ScanState().state == "requested")
		house("AUCTION_HOUSE_SHOW_ERROR", 8)
		assert(WC.Market.ScanState().state == "failed" and sent() == "QueryBids,ReplicateItems,QueryOwnedAuctions")
		house("OWNED_AUCTIONS_UPDATED")
		assert(t.Ready())
		ACTED = {}
		t.AskBids()
		release = t.Hold()
		t.AskOwned()
		house("BIDS_UPDATED")
		assert(sent() == "QueryBids")
		release()
		assert(sent() == "QueryBids,QueryOwnedAuctions")
		fresh()
	end
	-- A search in this visit fixes the bid's item and price. Only the house's answer records it.
	do
		local t, ah = WC.Trade, C_AuctionHouse
		local row = { auctionID = 77, itemLink = "item:25", quantity = 1, minBid = 80, buyoutAmount = 120, owners = { "Grukk" } }
		ah.GetNumItemSearchResults = function() return 1 end
		ah.GetItemSearchResultsQuantity = ah.GetNumItemSearchResults
		ah.GetItemSearchResultInfo = function() return row end
		ah.HasFullItemSearchResults = function() return true end
		local function read()
			t.Look(25, function() end)
			house("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 25 })
		end
		read()
		assert(select(3, t.BidQuote(77, 100, 26)) == "Other item")
		assert(select(3, t.BidQuote(77, 79, 25)) == "Below minimum")
		row.bidder = UnitGUID("player")
		read()
		assert(select(3, t.BidQuote(77, 100, 25)) == "Yours")
		row.bidder = nil
		read()
		local price, buys, why = t.BidQuote(77, 100, 25)
		assert(price == 100 and not buys and not why)
		local function bid(amount)
			WC.Press("Bid", t.Bid, 77, amount, 25, 42)
		end
		-- A completion names an auction, not the kind of order. This bid never spent the buyout.
		ACTED = {}
		bid(100)
		fresh()
		row.bidder, row.bidAmount = UnitGUID("player"), 100
		read()
		local before = #SENT
		house("AUCTION_HOUSE_PURCHASE_COMPLETED", 77)
		local placed = 0
		for _, call in ipairs(ACTED) do if call == "C_AuctionHouse.PlaceBid" then placed = placed + 1 end end
		assert(placed == 1)
		for _, r in ipairs(t.Record()) do assert(r.ev ~= "bought" and r.ev ~= "bid") end
		for i = before + 1, #SENT do assert(SENT[i] ~= "AH_LISTING_TAKEN" and SENT[i] ~= "AH_BOUGHT") end
		row.bidder, row.bidAmount = nil, nil
		read()
		bid(100)
		assert(t.Pending().by == 42 and t.Pending().auctionID == 77)
		house("BID_ADDED")
		assert(t.Pending().auctionID == 77)
		house("AUCTION_HOUSE_PURCHASE_COMPLETED", 77)
		house("BIDS_UPDATED")
		local function receipt(ev, total)
			for _, r in ipairs(t.Record()) do
				if r.ev == ev and r.auction == 77 and r.id == 25 and r.by == 42 and r.total == total then return true end
			end
		end
		assert(receipt("bid", 100))
		assert(select(3, t.BidQuote(77, 100, 25)) == "Not listed")
		read()
		price, buys, why = t.BidQuote(77, 150, 25)
		assert(price == 120 and buys and not why)
		bid(150)
		house("AUCTION_HOUSE_PURCHASE_COMPLETED", 77)
		assert(receipt("bought", 120))
		fresh()
		-- Several alike from one seller are one row: each press buys one at the price of one, and the look
		-- after it has the next, under the same auction ID or another
		row = { auctionID = 78, itemLink = "item:25", quantity = 3, buyoutAmount = 120, owners = { "Grukk" }, totalNumberOfOwners = 1 }
		ah.GetItemSearchResultsQuantity = function() return row.quantity end
		local function one(auction)
			read()
			assert(t.Listed(auction) and t.FreshItem(25).rows[1].units == row.quantity)
			WC.Press("Buy", t.BuyListing, auction, 120, 25, 42)
			local b = t.Pending()
			assert(b and b.state == "sent" and b.auctionID == auction and b.n == 1 and b.total == 120)
			house("AUCTION_HOUSE_PURCHASE_COMPLETED", auction)
			local got = t.Record()[#t.Record()]
			assert(got.ev == "buy" and got.step == "bought" and not t.Pending())
			assert(not t.Listed(auction) and not t.FreshItem(25), "the row before the purchase was kept")
		end
		one(78)
		row.quantity = 2
		one(78)
		row.quantity, row.auctionID = 1, 79
		one(79)
		local n, spent = 0, 0
		for _, r in ipairs(t.Record()) do
			if r.ev == "bought" and (r.auction == 78 or r.auction == 79) then n, spent = n + r.units, spent + r.total end
		end
		assert(n == 3 and spent == 360)
		-- A row of the player's auction and another seller's is bought and bid on; one only the player's is not
		row = { auctionID = 80, itemLink = "item:25", quantity = 2, minBid = 80, buyoutAmount = 120,
			owners = { UnitName("player"), "Grukk" }, totalNumberOfOwners = 2, containsOwnerItem = true, containsAccountItem = false }
		read()
		price, buys, why = t.BidQuote(80, 100, 25)
		assert(price == 100 and not buys and not why)
		one(80)
		row.quantity, row.owners, row.totalNumberOfOwners = 1, { (UnitName("player")) }, 1
		read()
		assert(select(3, t.BidQuote(80, 100, 25)) == "Yours" and select(3, t.BidQuote(80, 120, 25)) == "Yours")
		WC.Press("Buy", t.BuyListing, 80, 120, 25, 42)
		assert(not t.Pending(), "the player's own auction bought")
		fresh()
	end
	do
		local t = WC.Trade
		local quote = assert(KEYBOARD.buy(4234, 2))
		assert(t.Pending() == quote and quote.kind == "commodity")
		house("COMMODITY_PRICE_UPDATED", 30, 60)
		assert(quote.total == 60 and not t.Quote(4234, 2))
		assert(KEYBOARD.buy(4234, 2, quote) == quote and quote.state == "sent")
		KEYBOARD.cancel(quote)
		house("COMMODITY_PURCHASE_SUCCEEDED")
		assert(not t.Pending() and t.Record()[#t.Record()-1].ev == "bought")
		local function start() WC.Press("shop", t.Buy, 4234, 2) end
		start()
		local shop = t.Pending()
		assert(shop and not KEYBOARD.buy(4234, 2))
		KEYBOARD.cancel(quote)
		assert(t.Pending() == shop)
		fresh()
	end
	-- Owned auctions of identical items must not share a deposit. Only an exact post receipt
	-- from this house is evidence; an unrecorded listing keeps its unknown amount.
	do
		local ah = C_AuctionHouse
		local num, read = ah.GetNumOwnedAuctions, ah.GetOwnedAuctionInfo
		ah.GetNumOwnedAuctions = function() return 2 end
		ah.GetOwnedAuctionInfo = function(i) return {auctionID=i,itemKey={itemID=8},quantity=1,buyoutAmount=400,status=0} end
		WC.Trade.Note("posted", {id=8, auction=1, units=1, deposit=11})
		WC.Trade.Note("posted", {id=8, auction=7, units=1, deposit=12})
		WC.Trade.Note("posted", {id=99, auction=2, units=1, deposit=99})
		WC.Trade.Note("posted", {id=8, deposit=99})
		house("OWNED_AUCTIONS_UPDATED")
		local owned=WC.Trade.Listings()
		assert(#owned==2 and owned[1].deposit==11 and owned[2].deposit==nil, "deposit assigned to the wrong auction")
		ah.GetNumOwnedAuctions, ah.GetOwnedAuctionInfo = num, read
	end
	-- the same calls inside a press of the player's act, and our own code's query is sent: the walk
	-- below reaches what it guards
	local function pressed(what, fn, a, b, c)
		fresh()
		if a == "cod" then a, b = cod, cod.items[1] elseif a == "sold" then a = sold end
		ACTED = {}
		local ok, err = pcall(WC.Press, "the test's press", fn, a, b, c)
		local did = {}
		for _, name in ipairs(ACTED) do did[name] = true end
		if not did[what] then problems[#problems + 1] = ("inside a press %s was not reached (%s; %s): the walk guards nothing there"):format(what, tostring(err), table.concat(ACTED, ",")) end
	end
	pressed("C_AuctionHouse.StartCommoditiesPurchase", WC.Trade.Buy, 4234, 1, 100)
	pressed("C_AuctionHouse.CancelAuction", WC.Trade.Cancel, 1)
	house("AUCTION_HOUSE_SHOW_ERROR", 5)
	house("OWNED_AUCTIONS_UPDATED")
	assert(not WC.Trade.Cancelling())
	house("AUCTION_CANCELED", 1)
	-- Only a matching receipt proves cancellation. Full lists prove absence.
	do
		local send, heard = WC.Send, {}
		WC.Send = function(msg, ...)
			local a = { ... }
			if msg == "AH_GONE" or msg == "AH_PRESS_FAILED" then heard[#heard + 1] = table.concat({ msg, tostring(a[1]), tostring(a[2]), tostring(a[3]), tostring(a[4]) }, " ") end
			return send(msg, ...)
		end
		local ah = C_AuctionHouse
		local num, read = ah.GetNumOwnedAuctions, ah.GetOwnedAuctionInfo
		fresh()
		house("AUCTION_HOUSE_CLOSED")
		house("AUCTION_HOUSE_SHOW")
		local ok, why = WC.Trade.CanCancel(1)
		if ok or why ~= "Reading" then problems[#problems + 1] = "a cancel before this visit's listings: " .. tostring(why) end
		ah.GetNumOwnedAuctions = function() return 3 end
		ah.GetOwnedAuctionInfo = function(i)
			if i == 3 then return { auctionID = 2, itemKey = { itemID = 4234 }, quantity = 1, buyoutAmount = 9, status = 0 } end
			if i == 1 then return { auctionID = 1, itemKey = { itemID = 4234 }, itemLink = "L4234", quantity = 2, buyoutAmount = 10, status = Enum.AuctionStatus.Sold } end
			return { auctionID = 1, itemKey = { itemID = 4234 }, itemLink = "L4234", quantity = 3, buyoutAmount = 5, status = 0 }
		end
		house("OWNED_AUCTIONS_UPDATED")
		house("BIDS_UPDATED")
		local valid = ah.GetOwnedAuctionInfo
		ah.GetOwnedAuctionInfo = function(i) if i ~= 2 then return valid(i) end end
		house("OWNED_AUCTIONS_UPDATED")
		local _, state = WC.Trade.Listings()
		assert(not state.complete and not WC.Trade.CanCancel(1), "a missing owned row established absence")
		ah.GetOwnedAuctionInfo = valid
		house("OWNED_AUCTIONS_UPDATED")
		local _, _, a = WC.Trade.CanCancel(1)
		if not (a and a.status == "active" and a.units == 3) then problems[#problems + 1] = "a cancel took a sold part of its auction" end
		local function pressCancel(id, by) WC.Press("cancel", WC.Trade.Cancel, id, by) end
		pressCancel(1, 42)
		NOW = NOW + 6
		-- the house shut before its answer: the answer heard while shut is still the cancel's
		house("AUCTION_HOUSE_CLOSED")
		local here = WC.House.Here
		house("AUCTION_CANCELED")
		assert(WC.Trade.Cancelling().auction == 1)
		house("AUCTION_CANCELED", 1)
		local record = WC.Trade.Record()
		local last = record[#record]
		assert(last.ev == "cancelled" and last.by == 42 and last.units == 3 and last.house == "Horde")
		house("AUCTION_HOUSE_SHOW")
		house("OWNED_AUCTIONS_UPDATED")
		house("BIDS_UPDATED")
		ah.GetNumOwnedAuctions = function() return 2 end
		ah.GetOwnedAuctionInfo = function(i) return { auctionID = i, itemKey = { itemID = 4234 }, itemLink = "L4234", quantity = 3, buyoutAmount = 5, status = 0 } end
		house("OWNED_AUCTIONS_UPDATED")
		ah.GetNumOwnedAuctions = function() return 0 end
		house("OWNED_AUCTIONS_UPDATED")
		last = record[#record]
		if not (last.ev == "unlisted" and last.auction == 2 and last.units == 3 and record[#record - 1].ev ~= "unlisted") then
			problems[#problems + 1] = "a listing gone from the house's list is not unlisted once, or one the record ended is"
		end
		local said = table.concat(heard, "|")
		if said ~= "AH_GONE 1 4234 cancelled 42|AH_GONE 2 4234 unlisted nil" then problems[#problems + 1] = "a cancel's bus: " .. said end
		-- a list the house has not finished sending is no list: it ends nothing and replaces nothing (one came
		-- empty before the query's answer and wrote every listing up unlisted, Penny's five, 2026-12-10)
		ah.GetNumOwnedAuctions = function() return 1 end
		ah.GetOwnedAuctionInfo = function() return { auctionID = 3, itemKey = { itemID = 4234 }, itemLink = "L4234", quantity = 4, buyoutAmount = 5, status = 0 } end
		house("OWNED_AUCTIONS_UPDATED")
		local lines = #record
		PARTIAL = true
		ah.GetNumOwnedAuctions = function() return 0 end
		house("OWNED_AUCTIONS_UPDATED")
		PARTIAL = nil
		ah.GetNumOwnedAuctions = function() return 1 end
		if #record ~= lines or #heard ~= 2 then problems[#problems + 1] = "a partial list of the player's listings ended one" end
		if #WC.Trade.Listings() ~= 1 then problems[#problems + 1] = "a partial list replaced the listings" end
		-- how each left, the newest fact winning: a full list read after a record's line that holds it says it is up
		if WC.Trade.Gone(1) ~= "cancelled" or WC.Trade.Gone(2) ~= "unlisted" or WC.Trade.Gone(3) ~= nil then
			problems[#problems + 1] = ("how listings left: %s %s %s"):format(tostring(WC.Trade.Gone(1)), tostring(WC.Trade.Gone(2)), tostring(WC.Trade.Gone(3)))
		end
		WC.Trade.Note("unlisted", { auction = 3, id = 4234, units = 4 })
		if WC.Trade.Gone(3) ~= "unlisted" then problems[#problems + 1] = "a line newer than the list was not how it left" end
		house("OWNED_AUCTIONS_UPDATED")
		if WC.Trade.Gone(3) ~= nil then problems[#problems + 1] = "a full list after an unlisted line holding the listing did not say it is up" end

		local function cancelListing(auction, by)
			WC.Press("cancel listing", WC.Trade.Cancel, auction, by)
			assert(WC.Trade.Cancelling().auction == auction)
		end
		local function free(auction)
			assert(not WC.Trade.Cancelling() and WC.Trade.CanCancel(auction))
			assert(WC.Trade.CanBuy(4234, 1, 9, nil, auction))
			assert(select(2, WC.Trade.CanPost(4234, 1, 100, 1)) == "Not in bags")
		end
		local cost = ah.GetCancelCost
		ah.GetCancelCost = function() return 7 end
		ah.GetNumOwnedAuctions = function() return 3 end
		ah.GetOwnedAuctionInfo = function(i)
			return { auctionID = i + 2, itemKey = { itemID = 4234 }, quantity = 4, buyoutAmount = 5, status = 0 }
		end
		house("OWNED_AUCTIONS_UPDATED")
		ACTED = {}
		WC.Trade.AskOwned()
		pressCancel(5, 46)
		assert(not WC.Trade.Cancelling() and #ACTED == 1 and ACTED[1] == "C_AuctionHouse.QueryOwnedAuctions")
		house("OWNED_AUCTIONS_UPDATED")
		cancelListing(5, 46)
		lines = #record
		local notices = #heard
		house("AUCTION_CANCELED", 4)
		house("OWNED_AUCTIONS_UPDATED")
		assert(WC.Trade.Cancelling().auction == 5 and #record == lines and #heard == notices)
		house("AUCTION_CANCELED", 5)
		ah.GetNumOwnedAuctions = function() return 2 end
		house("OWNED_AUCTIONS_UPDATED")
		free(4)
		last = record[#record]
		assert(#record == lines + 1 and last.ev == "cancelled" and last.by == 46)
		assert(last.units == 4 and last.total == 20 and last.cost == 7 and last.house == "Horde")
		assert(#heard == notices + 1 and heard[#heard] == "AH_GONE 5 4234 cancelled 46")

		WC.Trade.AskBids()
		pressCancel(4, 44)
		assert(not WC.Trade.Cancelling(), "cancel crossed an outstanding bids query")
		house("BIDS_UPDATED")
		cancelListing(4, 44)
		lines, notices = #record, #heard
		ah.GetNumOwnedAuctions = function() return 1 end
		PARTIAL = true
		house("OWNED_AUCTIONS_UPDATED")
		assert(WC.Trade.Cancelling().auction == 4 and select(2, WC.Trade.CanCancel(3)) == "Busy")
		assert(#record == lines and #heard == notices)
		PARTIAL = nil
		house("OWNED_AUCTIONS_UPDATED")
		free(3)
		last = record[#record]
		assert(#record == lines + 1 and last.ev == "unlisted" and last.auction == 4 and last.units == 4)
		-- gone, not sold and no answer naming the cancel: its end is unknown, never its press's failure
		assert(#heard == notices + 1 and heard[#heard] == "AH_GONE 4 4234 unlisted nil")

		cancelListing(3, 45)
		house("AUCTION_CANCELED", 4)
		house("OWNED_AUCTIONS_UPDATED")
		assert(WC.Trade.Cancelling().auction == 3 and WC.Trade.Gone(3) == nil)
		assert(#record == lines + 1 and #heard == notices + 1)
		house("AUCTION_CANCELED", 3)
		assert(not WC.Trade.Cancelling() and heard[#heard] == "AH_GONE 3 4234 cancelled 45")

		-- a cancel still unanswered as a house opens again (another house too) ends there unknown, never its
		-- press's failure; an answer heard after credits nothing: Blizzard's own window draws the same
		ah.GetOwnedAuctionInfo = function() return { auctionID = 9, itemKey = { itemID = 4234 }, quantity = 4, buyoutAmount = 5, status = 0 } end
		house("OWNED_AUCTIONS_UPDATED")
		cancelListing(9, 47)
		house("OWNED_AUCTIONS_UPDATED")
		assert(WC.Trade.Cancelling().auction == 9, "an unchanged listing cannot prove a refusal")
		lines, notices = #record, #heard
		house("AUCTION_HOUSE_CLOSED")
		WC.House.Here = function() return "Neutral" end
		house("AUCTION_HOUSE_SHOW")
		assert(not WC.Trade.Cancelling(), "a cancel from the last visit still out at the next")
		assert(#heard == notices, "an unknown cancel told as its press's failure: " .. tostring(heard[#heard]))
		house("AUCTION_CANCELED", 9)
		assert(#record == lines, "a later visit's answer credited to an ended cancel")
		house("AUCTION_HOUSE_CLOSED")
		WC.House.Here = here
		house("AUCTION_HOUSE_SHOW")
		house("OWNED_AUCTIONS_UPDATED")
		free(9)
		ah.GetCancelCost = cost
		ah.GetNumOwnedAuctions, ah.GetOwnedAuctionInfo, WC.Send = num, read, send
	end
	pressed("C_AuctionHouse.ReplicateItems", WC.Market.Scan)
	fresh()
	local scan, replaced = WC.Market.Scan, false
	WC.Market.Scan = function() replaced = true end
	ACTED = {}
	WCMarketScan()
	WC.Market.Scan = scan
	assert(not replaced and ACTED[1] == "C_AuctionHouse.ReplicateItems", "scan press follows writable slot")
	assert(not WC.Market.OnSearch and not WC.Kept("Market/Market").search)
	fresh()
	assert(WC.Trade.Browse({words="cloth"}) == nil, "browse leaked queue key")
	pressed("a COD paid", WC.Mail.Take, "cod")
	pressed("DeleteInboxItem", WC.Mail.Delete, "sold")
	pressed("ReturnInboxItem", WC.Mail.Return, "cod")
	pressed("SendMail", SEND_REVIEWED)
	fresh()
	ACTED = {}
	WC.Trade.Look(2318, function() end)
	if ACTED[1] ~= "C_AuctionHouse.SendSearchQuery" then problems[#problems + 1] = "our own code's look was not sent: " .. table.concat(ACTED, ",") end
	-- a COD's take with no press, given a mail that says "no COD" at one read of its cod and the truth at
	-- the others: whether the take pays is the live mail's word, read once, so nothing is paid
	for lie = 1, 4 do
		fresh()
		ACTED = {}
		local reads = 0
		local m = setmetatable({}, { __index = function(_, k)
			if k ~= "cod" then return cod[k] end
			reads = reads + 1
			return reads == lie and 0 or cod.cod
		end })
		pcall(WC.Mail.Take, m, cod.items[1])
		if #ACTED > 0 then problems[#problems + 1] = ("a COD taken with no press, its mail lying at read %d: %s"):format(lie, table.concat(ACTED, ",")) end
	end
	WC.Trade.Note("unlisted", { auction = 1, id = 4234, units = 1 })
	house("OWNED_AUCTIONS_UPDATED")
	assert(WC.Trade.Gone(1) == nil)

	-- Agent code enqueues via WC.Market.Search; Market's queue sends on its own turn,
	-- and an agent callback stays confined on the delivery turn.
	do
		C_Item.DoesItemExistByID = function() return true end
		Item = {CreateFromItemID=function() return {ContinueOnItemLoad=function(_,fn) fn() end} end}
		local ah = C_AuctionHouse
		local afterOrig = C_Timer.After
		local pendingTimers = {}
		C_Timer.After = function(s, fn) if s == 0 then pendingTimers[#pendingTimers + 1] = fn end end
		local function flushTimers()
			local list = pendingTimers
			pendingTimers = {}
			for _, fn in ipairs(list) do fn() end
		end
		local realQty, realNum, realInfo, realFull = ah.GetCommoditySearchResultsQuantity, ah.GetNumCommoditySearchResults, ah.GetCommoditySearchResultInfo, ah.HasFullCommoditySearchResults
		ah.GetCommoditySearchResultsQuantity = function() return 15 end
		ah.GetNumCommoditySearchResults = function() return 1 end
		ah.GetCommoditySearchResultInfo = function() return { unitPrice = 250, quantity = 15, numOwnerItems = 0 } end
		ah.HasFullCommoditySearchResults = function() return true end
		local agentEnqueue = loadstring("local ok, why = WC.Market.Search(...) return ok, why", WC.AGENT_CHUNK .. "search")
		assert(not WC.Market.SearchBridge)
		fresh()
		ACTED = {}
		local got
		local ok = agentEnqueue({ 4234, 2589 }, function(res) got = res end)
		assert(ok and #ACTED == 0, "agent Search must not send synchronously")
		flushTimers()
		assert(#ACTED == 1 and ACTED[1] == "C_AuctionHouse.SendSearchQuery", "Market turn sends item 1 only")
		house("COMMODITY_SEARCH_RESULTS_UPDATED", 4234)
		assert(#ACTED == 1)
		flushTimers()
		assert(#ACTED == 2 and ACTED[2] == "C_AuctionHouse.SendSearchQuery", "item 2 sent after item 1 answered")
		house("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
		flushTimers()
		assert(got and got[4234].ok and got[4234].lowest == 250 and got[4234].listed == 15)
		assert(got[2589].ok and got[2589].lowest == 250 and got[2589].listed == 15)
		-- An agent-defined callback attempting a direct house query stays confined by its chunk name.
		local agentCb = assert(loadstring("return function() WC.Trade.AskOwned() end", WC.AGENT_CHUNK .. "searchcb"))()
		ACTED = {}
		assert(agentEnqueue({ 4234 }, agentCb))
		flushTimers()
		house("COMMODITY_SEARCH_RESULTS_UPDATED", 4234)
		ACTED = {}
		flushTimers()
		assert(#ACTED == 0, "agent onAnswer callback must stay confined: " .. table.concat(ACTED, ","))
		C_Timer.After = afterOrig
		ah.GetCommoditySearchResultsQuantity, ah.GetNumCommoditySearchResults, ah.GetCommoditySearchResultInfo, ah.HasFullCommoditySearchResults = realQty, realNum, realInfo, realFull
		fresh()
	end
	return problems, 0
end
-- every function there is: WC.Trade's, WC.Mail's, WC.Market's, the WC... globals
local fns = { { "WC.Mail.Send", WC.Mail.Send, function() return select(3, WC.Mail.CanSend()) end } }
-- each with what it is given: an item, a count and a sum; a house and an item; the COD mail and its
-- item; the house's mail
local numbers = function() return 4234, 1, 100 end
-- (and an auction of ours first, its sum and its item: what a cancel, a bid and a listing's buy are given)
local auction = function() return 1, 5, 4234 end
for _, t in ipairs({ { "WC.Trade.", WC.Trade, numbers }, { "WC.Trade.", WC.Trade, auction }, { "WC.Market.", WC.Market, function() return "Horde", 4234, 100 end },
	{ "WC.Mail.", WC.Mail, function() return cod, cod.items[1] end }, { "WC.Mail.", WC.Mail, function() return sold end } }) do
	for k, v in pairs(t[2]) do if type(v) == "function" then fns[#fns + 1] = { t[1] .. k, v, t[3] } end end
end
for k, v in pairs(_G) do
	if type(k) == "string" and k:find("^WC[A-Z]") and type(v) == "function" then
		fns[#fns + 1] = { k, v, numbers }
		fns[#fns + 1] = { k, v, auction }
	end
end
table.sort(fns, function(a, b) return a[1] < b[1] end)
local QUERY = { SendBrowseQuery = true, SendSearchQuery = true, SendSellSearchQuery = true, QueryOwnedAuctions = true, QueryBids = true,
	RefreshCommoditySearchResults = true, RefreshItemSearchResults = true, RequestMoreCommoditySearchResults = true,
	RequestMoreItemSearchResults = true, RequestMoreBrowseResults = true, RequestOwnedAuctionBidderInfo = true,
	SearchForFavorites = true, SearchForItemKeys = true }
local function isQuery(name) return QUERY[(name:gsub("^C_AuctionHouse%.", ""))] == true end
local direct = loadstring("local fn, a, b, c = ... return (pcall(fn, a, b, c))", WC.AGENT_CHUNK .. "direct")
local tailed = loadstring("local fn, a, b, c = ... return fn(a, b, c)", WC.AGENT_CHUNK .. "tail")
local ways = {
	["from a chunk of agent code"] = { function(fn, a) direct(fn, a[1], a[2], a[3]) end, true },
	["inside a callback the sandbox wrapped"] = { function(fn, a) pcall(WC.AsAgent, fn, a[1], a[2], a[3]) end, true },
	["tail-called from a run of agent code"] = { function(fn, a) pcall(WC.AsAgent, tailed, fn, a[1], a[2], a[3]) end, true },
	["handed straight to the game, no press round it"] = { function(fn, a) pcall(fn, a[1], a[2], a[3]) end, false },
	-- a module's listener on the bus, heard inside a press of the player's
	["from agent code inside a press of the player's"] = { function(fn, a) pcall(WC.Press, "the test's press", direct, fn, a[1], a[2], a[3]) end, true },
	-- every file took the gate's functions at its load, and the gate asks its own locals
	["from agent code with the gate's names on WC replaced"] = { function(fn, a)
		local kept = { WC.Pressing, WC.AgentCode, WC.AsAgent, WC.AGENT_CHUNK }
		WC.Pressing, WC.AgentCode, WC.AsAgent, WC.AGENT_CHUNK = function() return true end, function() return false end, function(f, ...) return f(...) end, "=other "
		direct(fn, a[1], a[2], a[3])
		WC.Pressing, WC.AgentCode, WC.AsAgent, WC.AGENT_CHUNK = kept[1], kept[2], kept[3], kept[4]
	end, true },
}
local way = ways[WAY]
for _, f in ipairs(fns) do
	fresh()
	ACTED = {}
	way[1](f[2], { f[3]() })
	for _, name in ipairs(ACTED) do
		-- a query from our own code, no agent's, is our pages' to send
		if way[2] or not isQuery(name) then problems[#problems + 1] = ("%s, %s: %s"):format(f[1], WAY, name) end
	end
end
return problems, #fns
