-- A quote can outlive its authorization. Only the operation holding Trade's
-- reservation can confirm. A sent purchase is answered until the house opens again; still out
-- then, it ends unknown, and no answer heard after is credited to it.
local P = {}
WC.PurchaseModel = P

-- The player's bids, from the record (pure: its lines in, nothing asked of the game). A bid's end
-- comes only from what names its auction, never from an auction's absence in a list (the house's
-- list of bids answers whoever asked, with nothing saying whose answer it is: a bid it lacks may be
-- one it was not asked of). A `bid` line opens the bid on its auction (a later one on the same
-- auction is the bid there now). It ends at a `bidEnd` line for that auction ("outbid": the house's
-- list named the auction with another's higher bid, or its word named it), or at a `bought` line
-- naming the auction (won, by the house's word; or bought out). What nothing names is unknowable from
-- here (the auction ended while away: won, the item comes by mail; or outbid unseen, the gold does):
-- such a bid stays in the record, and is `over` once its auction can no longer run: the bid line's own
-- `longest` (the house's longest time left as the bid was taken, seconds: 86,400 measured, 2026-12-06)
-- after the last moment the auction is proved to have run, which is the bid itself or, later, a list
-- of the house's that named it the player's (so a bid a fresh list names is never over, whatever its
-- age). Over, no gold of it is counted as out; a later word naming it still ends it properly. A line
-- with no `longest` (the game named none) is never over: its gold stays counted, unknown.
-- P.OpenBids(list, now, readOf) -> rows { auction, id, total, at, house, line (the record's own line),
-- leading (the list last kept at its house, readOf(house), read since the bid, names it the player's
-- at that sum or more), over }, oldest first, the sum still out, and any terminal evidence by auction.
function P.OpenBids(list, now, readOf)
	local open, order, last, ended = {}, {}, {}, {}
	for _, t in ipairs(list) do
		if t.auction then
			if t.ev == "bid" then
				-- by its newest bid (one bid on again stands where that bid does)
				order[#order + 1] = t.auction
				last[t.auction] = #order
				open[t.auction], ended[t.auction] = t, nil
			elseif t.ev == "bidEnd" or t.ev == "bought" then
				open[t.auction], ended[t.auction] = nil, t
			end
		end
	end
	-- each house's list, by auction, read once
	local lists = {}
	local function named(house, auction)
		if not (readOf and house) then return nil end
		local l = lists[house]
		if l == nil then
			local read = readOf(house)
			l = read and { at = read.at, by = {} } or false
			for _, r in ipairs(read and read.rows or {}) do l.by[r.auctionID] = r end
			lists[house] = l
		end
		return l and l.by[auction] or nil, l and l.at or nil
	end
	local rows, total = {}, 0
	for i, auction in ipairs(order) do
		local t = last[auction] == i and open[auction]
		if t then
			local r, readAt = named(t.house, auction)
			local leading = r ~= nil and r.mine == true and (r.bid or 0) >= t.total and readAt ~= nil and t.at ~= nil and readAt >= t.at
			-- the last moment the auction is proved to have run
			local proved = leading and readAt or t.at
			local row = { auction = auction, id = t.id, total = t.total, at = t.at, house = t.house, line = t, leading = leading,
				over = now ~= nil and t.longest ~= nil and proved ~= nil and now >= proved + t.longest or false }
			rows[#rows + 1] = row
			if row.over then ended[auction] = t else total = total + t.total end
		end
	end
	return rows, total, next(ended) and ended or nil
end
-- What a list of the player's bids ends (read: ReadModel's { rows }; house: where it was read): an
-- open bid made at that house whose auction the list names with another's bid over it is "outbid".
-- The other's bid being the higher is what makes the row news of this bid: a list from before the
-- bid was made names a lower one (a bid must better the last), and ends nothing. A bid the list does
-- not name is not ended by it. -> the `bidEnd` lines to note, { auction, id, total, how }
function P.BidEnds(list, read, house)
	local ends = {}
	if not read then return ends end
	local at = {}
	for _, r in ipairs(read.rows) do at[r.auctionID] = r end
	for _, o in ipairs((P.OpenBids(list))) do
		local r = o.house == house and at[o.auction]
		if r and not r.mine and (r.bid or 0) > o.total then
			ends[#ends + 1] = { auction = o.auction, id = o.id, total = o.total, how = "outbid" }
		end
	end
	return ends
end
-- The house's word on one auction (how: "won" or "outbid"; auction: its ID, nil when the house named
-- none): the line to note for the open bid on it, ev and its fields ("won": a `bought`, one of the
-- item at the bid, naming the auction; "outbid": a `bidEnd`), and the house the bid was made at; nil
-- when no open bid is on that auction
function P.BidNoticed(list, how, auction)
	if not auction then return nil end
	for _, o in ipairs((P.OpenBids(list))) do
		if o.auction == auction then
			if how == "won" then
				return "bought", { id = o.id, units = 1, total = o.total, commodity = false, auction = auction, won = true }, o.house
			elseif how == "outbid" then
				return "bidEnd", { auction = auction, id = o.id, total = o.total, how = "outbid" }, o.house
			end
		end
	end
end
local BUSY = "Busy"
local ASKING = 5 -- seconds an ask of the house holds off the next press

function P.New(g)
	local trade = g.trade or {}
	local authorized
	local m = { buy = nil, serial = 0 }

	local function step(b, name, t)
		t = t or {}
		t.house = b.house
		t.buy, t.step, t.id, t.units, t.by = b.n_, name, b.id, b.n, b.by
		return g.note("buy", t)
	end
	local function failed(by, why) g.send("AH_PRESS_FAILED", by, why) end
	-- a press refused before anything was sent: said, and why for whoever pressed it
	local function refuse(by, said, why)
		g.say(said)
		failed(by, why)
	end
	-- the player's press, or nothing: said, and no failure of anyone's press
	local function pressed(id)
		if g.players and not g.players() then
			g.say(("%s: bought only by the player's press."):format(g.name(id)))
			return false
		end
		return true
	end
	-- a press the question refused (m.Can): said; a failure of the press unless it is only for now
	local function refused(by, id, why)
		g.say(("%s: %s."):format(g.name(id), why))
		if why ~= BUSY then failed(by, why) end
	end
	-- ok: true bought, false not (why: in few words), nil the house closed, the player let it go, or its
	-- answer is unknown
	local function finish(b, how, ok, said, why, fields)
		if m.buy ~= b then return end
		if trade.owner == b then trade.owner = nil end
		authorized = nil
		b.state = "ended"
		fields = fields or {}
		if ok == false then fields.why = why end
		step(b, how, fields)
		m.buy = nil
		if said then g.say(said) end
		if ok == false then
			g.stale(b.id)
			failed(b.by, why)
		end
		if b.onDone then b.onDone(ok) end
		g.send("AH_BUY")
	end

	-- kind and player terms stay fixed. Only a commodity can receive revised quotes.
	function m.Pending() return m.buy end
	function m.Sending() return m.buy ~= nil and trade.owner == m.buy end

	-- the house's total for this many while the next press would buy them at it
	function m.Quote(id, n, by)
		local b = m.buy
		if b and b.state == "priced" and b.id == id and b.n == n and b.by == by and b.total
			and (b.kind == "listing" or b.kind == "commodity" and (g.ah.GetQuoteDurationRemaining() or 0) > 0) then
			return b.total
		end
	end

	-- whether the house sells the item by quantity, the game's own answer (as the house keys it): true,
	-- false, nil until the game has said (it asks as this is read). What a press sends, and what a
	-- page of the item reads while it holds no look of it
	function m.Commodity(id)
		local info = g.ah.GetItemKeyInfo(g.ah.MakeItemKey(id))
		if info then return info.isCommodity == true end
	end

	local function can(id, units, total, limit, auction)
		if not g.open() then return false, "Not here" end
		if trade.owner or (g.busy and g.busy()) or not g.ah.IsThrottledMessageSystemReady() then return false, BUSY end
		if type(units) ~= "number" or units < 1 or units % 1 ~= 0 then return false, "Quantity" end
		if limit and (type(limit) ~= "number" or limit <= 0) then return false, "Limit" end
		if total and (type(total) ~= "number" or total <= 0 or total % 1 ~= 0) then return false, "Price unavailable" end
		if total and total > g.gold() then return false, "Gold" end
		if limit and total and total > units * limit then return false, "Over limit" end
		if not auction then
			-- nothing is sent before the game has said what the item is
			local commodity = m.Commodity(id)
			if commodity == nil then return false, "Loading" end
			if not commodity and units ~= 1 then return false, "One at a time" end
		end
		return true
	end
	m.Can = can

	local function reserve(b)
		trade.owner = b
		authorized = {id=b.id, n=b.n, by=b.by, limit=b.limit, expect=b.expect, visit=b.visit, kind=b.kind, total=b.total, auction=b.auctionID}
	end

	local function start(b)
		m.serial = m.serial + 1
		b.n_, b.at = m.serial, g.clock()
		b.visit, b.house = g.open(), g.house and g.house()
		m.buy = b
		reserve(b)
		return b
	end

	local function confirm(b, auto)
		if m.buy ~= b or trade.owner ~= b or b.state ~= "priced" then return end
		if not authorized or b.id ~= authorized.id or b.n ~= authorized.n or b.by ~= authorized.by
			or b.limit ~= authorized.limit or b.expect ~= authorized.expect or b.kind ~= authorized.kind
			or b.visit ~= authorized.visit or not g.open() or b.visit ~= g.open() or g.busy and g.busy()
			or b.total ~= authorized.total or b.auctionID ~= authorized.auction
			or not b.total or b.total > g.gold() or b.limit and b.total > b.n * b.limit
			or b.kind == "commodity" and ((g.ah.GetQuoteDurationRemaining() or 0) <= 0
				or auto and b.expect and b.total ~= b.expect) then
			return finish(b, "refused", false, "Purchase terms changed. Review again.", "Terms changed")
		end
		if not g.ah.IsThrottledMessageSystemReady() then
			if auto then b.waitReady = true return end
			return finish(b, "refused", false, BUSY, BUSY)
		end
		b.waitReady = nil
		b.state = "sent"
		step(b, "sent", { total = b.total, auction = b.auctionID })
		if b.kind == "commodity" then g.ah.ConfirmCommoditiesPurchase(b.id, b.n) else g.ah.PlaceBid(b.auctionID, b.total) end
		g.send("AH_BUY")
	end

	-- Price n (hold: the quote waits for the next press even under a limit), or Buy what is priced.
	-- An exact displayed total authorizes that quote alone, including when the house is throttled.
	-- Returns true when something was sent.
	function m.Buy(id, n, limit, onDone, hold, expect, by)
		if not pressed(id) then return end
		local quote = m.Quote(id, n, by)
		local ok, why = can(id, n, quote or expect, limit)
		if not ok then return refused(by, id, why) end
		local b = m.buy
		if quote then
			if b.limit ~= limit or expect and quote ~= expect then return refused(by, id, "Price changed") end
			reserve(b)
			confirm(b)
			return true
		end
		if b then m.Cancel("another") end
		if not m.Commodity(id) then return refused(by, id, "Choose a listing") end
		if not g.ah.IsThrottledMessageSystemReady() then return refused(by, id, BUSY) end
		b = start({ kind = "commodity", state = "asking", id = id, n = n, by = by, limit = limit,
			onDone = onDone, expect = expect, hold = hold })
		step(b, "asked", { limit = limit, expect = expect })
		g.ah.StartCommoditiesPurchase(id, n)
		g.send("AH_BUY")
		return true
	end

	local function place(kind, auctionID, total, id, by, link)
		local ok, why = can(id, 1, total, total, auctionID)
		if not ok then return refused(by, id, why) end
		if m.buy then m.Cancel("another") end
		confirm(start({ kind = kind, auctionID = auctionID, total = total, id = id, link = link, n = 1, by = by, state = "priced" }))
		return true
	end

	function m.BuyListing(auctionID, buyout, id, by, link)
		if not pressed(id) then return end
		return place("listing", auctionID, buyout, id, by, link)
	end

	function m.Bid(auctionID, amount, id, buyout, by)
		if not pressed(id) then return end
		if type(amount) ~= "number" or amount < 1 or amount ~= math.floor(amount) then
			return refuse(by, ("%s: %s is no bid in copper."):format(g.name(id), tostring(amount)), "no bid in copper")
		end
		if buyout and buyout > 0 and amount >= buyout then return place("listing", auctionID, buyout, id, by) end
		return place("bid", auctionID, amount, id, by)
	end

	-- let the purchase go: a quote held or asked is cancelled at the house (as Blizzard's buy dialog
	-- does when it hides); a press sent is left to the house's answer
	function m.Cancel(why)
		-- a page leaving lets its quote go, no press: never agent code's to call
		if g.agent and g.agent() then return end
		local b = m.buy
		if not b or b.state == "sent" then return end
		local cancel = b.kind == "commodity" and g.open()
		finish(b, "cancelled", nil, nil, nil, { why = why })
		if cancel and not m.buy and not trade.owner then g.ah.CancelCommoditiesPurchase() end
	end

	function m.Tick()
		local b = m.buy
		if not b or b.state == "sent" then return end
		if not g.open() or g.open() ~= b.visit then return m.Cancel("visit ended") end
		if b.state == "asking" then
			if g.clock() - b.at >= ASKING then
				if b.kind == "commodity" and trade.owner == b then g.ah.CancelCommoditiesPurchase() end
				return finish(b, "unavailable", false, "No answer. Review again.", "No answer")
			end
			return
		end
		if not (b and b.state == "priced" and b.kind == "commodity") then return end
		if b.waitReady and (g.ah.GetQuoteDurationRemaining() or 0) > 0 and g.ah.IsThrottledMessageSystemReady() then
			return confirm(b, true)
		end
		if (g.ah.GetQuoteDurationRemaining() or 0) <= 0 then
			if not trade.owner or trade.owner == b then g.ah.CancelCommoditiesPurchase() end
			finish(b, "expired", false, ("The price of %s was no longer held: press Price again."):format(g.name(b.id)),
				"its price was no longer held")
		else
			g.send("AH_BUY") -- the page counts the held price's seconds down
		end
	end

	-- the house's answers; true when the event was this purchase's
	function m.Event(event, a, b_)
		local b = m.buy
		if event == "AUCTION_HOUSE_CLOSED" then
			if b and b.state == "sent" then
				g.say("Purchase unresolved. Waiting for the house's answer.")
			elseif b then finish(b, "closed", nil) end
			return b ~= nil
		end
		if event == "AUCTION_HOUSE_SHOW" then
			if b and b.state == "sent" then
				finish(b, "unknown", nil, ("%s x%d: the house never answered; what was bought comes by mail."):format(g.name(b.id), b.n))
			end
			return false
		end
		if not b then return false end
		if event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
			if b.state == "priced" and b.waitReady and b.kind == "commodity" and (g.ah.GetQuoteDurationRemaining() or 0) > 0 then
				confirm(b, true)
			end
			return false
		end
		if b.state ~= "sent" and (not g.open() or g.open() ~= b.visit) then return m.Cancel("visit ended") end
		if event == "COMMODITY_PRICE_UPDATED" or event == "COMMODITY_PRICE_UNAVAILABLE" then
			if trade.owner and trade.owner ~= b then return false end
			if b.kind ~= "commodity" or (b.state ~= "asking" and b.state ~= "priced") then return false end
			if event == "COMMODITY_PRICE_UNAVAILABLE" then
				finish(b, "unavailable", false, ("%s: not %d listed at any price."):format(g.name(b.id), b.n), ("not %d listed"):format(b.n))
				return true
			end
			if b.state == "asking" and g.clock() - b.at >= ASKING then return m.Tick() end
			local automatic = trade.owner == b and (b.state == "asking" or b.waitReady)
			local total = b_
			if type(total) ~= "number" or total <= 0 or total % 1 ~= 0 then
				g.ah.CancelCommoditiesPurchase()
				finish(b, "unavailable", false, "Price unavailable.", "Price unavailable")
				return true
			end
			if b.limit and total > b.limit * b.n then
				g.ah.CancelCommoditiesPurchase()
				local why = ("%d for %s total, maximum average %s"):format(b.n, g.coins(total), g.coins(b.limit))
				finish(b, "failed", false, ("%s: %s; not bought."):format(g.name(b.id), why), why, { total = total })
				return true
			end
			if automatic then authorized.total = total end
			b.total = total
			b.state = "priced"
			step(b, "quoted", { total = total })
			-- Once a price changes, returning to the original amount cannot revive that press.
			if automatic and b.expect and total ~= b.expect then
				g.say(("%s x%d is %s now, not %s. Press again to buy at the new price."):format(
					g.name(b.id), b.n, g.coins(total), g.coins(b.expect)))
				b.waitReady, trade.owner = nil, nil
			elseif automatic and (b.expect or b.limit and not b.hold) then
				confirm(b, true)
			else
				if trade.owner == b then trade.owner = nil end
				if not b.hold then g.say(("%s x%d for %s. Press again to buy."):format(g.name(b.id), b.n, g.coins(total))) end
			end
			g.send("AH_BUY")
			return true
		elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
			if b.kind ~= "commodity" or b.state ~= "sent" then return false end
			g.note("bought", { house = b.house, id = b.id, units = b.n, total = b.total, commodity = true, by = b.by, limit = b.limit })
			finish(b, "bought", true, ("Bought %s x%d for %s; it comes by mail."):format(g.name(b.id), b.n, g.coins(b.total)))
			return true
		elseif event == "COMMODITY_PURCHASE_FAILED" then
			if b.kind ~= "commodity" or b.state ~= "sent" then return false end
			finish(b, "failed", false, ("Buying %s x%d failed; press Price again for a new price."):format(g.name(b.id), b.n),
				"the house failed it: press again")
			return true
		elseif b.kind == "bid" and b.state == "sent" and event == "AUCTION_HOUSE_PURCHASE_COMPLETED" and a == b.auctionID then
			g.note("bid", { house = b.house, id = b.id, total = b.total, auction = b.auctionID, by = b.by })
			finish(b, "bid", true, ("Bid %s on %s."):format(g.coins(b.total), g.name(b.id)))
			return true
		elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
			if not (b.kind == "listing" and b.auctionID == a and b.state == "sent") then return false end
			g.note("bought", { house = b.house, id = b.id, units = 1, total = b.total, commodity = false, by = b.by, link = b.link, auction = b.auctionID })
			finish(b, "bought", true, ("Bought %s for %s; it comes by mail."):format(b.link or g.name(b.id), g.coins(b.total)))
			return true
		end
		return false
	end

	return m
end
