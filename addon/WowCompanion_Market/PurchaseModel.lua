-- Buying at the auction house: the one purchase path, pure (every game call through `g`), so the
-- same code runs in the game and under tools/test_purchase.py. The post's twin (PostModel.lua).
--
-- One purchase is open at a time, its state forward only:
--   asking -> priced -> sent -> ended     a commodity: Price n (StartCommoditiesPurchase), the
--                                         house's quote, Buy (ConfirmCommoditiesPurchase), its answer;
--                                         with the sum the page showed (expect), a quote within it
--                                         is bought by the same press, a dearer one held
--   looking -> priced -> sent -> ended    an item sold by the listing (WCAHBuy): the search (every
--                                         version's listings, Trade's LookItem) finds its cheapest
--                                         listing, the quote names that listing's own link, and the
--                                         next press bids on that very auction
--   sent -> ended                         one listing at its buyout (the Buy page's one press: PlaceBid)
--   sent -> ended                         a bid on one auction (m.Bid: PlaceBid at the amount; one at or
--                                         over its buyout is that buyout), ended by the house's word that
--                                         it took it (BID_ADDED, its notification BidPlaced, g.bidPlaced,
--                                         or the auction's purchase completed) or its refusal; recorded
--                                         as `bid` (id, total, auction)
-- A press is never sent twice: once sent, no press buys until the house answers.
-- m.Can(id, units, total, limit, auction) is the one question of whether a press may buy now: true,
-- or false and why in a word ("Not here", "Busy", "Gold"; bought by its ID, "Loading"
-- until the game has said what the item is and "One at a time" for several of what is sold by the
-- listing); total what it would spend (a quote's, a listing's buyout, a bid; nil: not known until the
-- house prices it), auction the listing bought or bid on (nil: bought by its ID). A page asks it for
-- its row and every press here asks it first, so the two cannot disagree: a refusal is said only when
-- what was shown changed under the press.
-- A quote ends as a state: its time out (GetQuoteDurationRemaining 0, asked by Tick), the page left
-- or circle pressed (Cancel), the house closed: each cancels the house's purchase and is recorded.
-- Every step goes into the trade record as `buy` with `step` (asked, quoted, sent, and how it ended:
-- bought, bid, failed, unavailable, refused, cancelled, expired, closed); a purchase made is also the
-- `bought` record, a bid taken the `bid` record. A press that fails (refused before anything is sent, or ended
-- failed, unavailable, refused or expired) says why in few words: its record's `why`, and the bus's
-- AH_PRESS_FAILED(by, why), `by` naming who pressed (g.by: an errand step's button), so the step
-- pressed shows it; a press refused only for now ("Busy") is no failure.
--
-- Every press here (Buy, BuyListing, Bid) is the player's: its first line asks g.players() (Core's
-- WC.Pressing: inside a press of theirs) and does nothing outside one, whatever called it.
-- g: players() (nil: a test's, every call a press), ah (C_AuctionHouse), open() (the house), clock() (GetTime), gold() (GetMoney: nothing is sent past it), note(ev, t) (into the record, returns t), say(text),
-- send(msg, ...) (the bus: AH_BUY at each change), name(id), coins(c), gate(id, units, limit) -> ok, why
-- (refused before anything is sent, why told; nil: anyone may buy), search(id, done) (the item's listings, every version's:
-- done(rows, why), rows { each, units, mine, auctionID, link } or nil with why), after(s, fn),
-- by() (who pressed, named in this press's frame; nil: not said), busy() (another press of ours the
-- house has not answered: a post, a cancel; nil: none such).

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
-- at that sum or more), over }, oldest first; and the sum of those not over: the gold that may be out.
function P.OpenBids(list, now, readOf)
	local open, order, last = {}, {}, {}
	for _, t in ipairs(list) do
		if t.auction then
			if t.ev == "bid" then
				-- by its newest bid (one bid on again stands where that bid does)
				order[#order + 1] = t.auction
				last[t.auction] = #order
				open[t.auction] = t
			elseif t.ev == "bidEnd" or t.ev == "bought" then
				open[t.auction] = nil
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
			if not row.over then total = total + t.total end
		end
	end
	return rows, total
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
	local m = { buy = nil, refusal = nil, serial = 0 }

	local function step(b, name, t)
		t = t or {}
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
	-- ok: true bought, false not (why: in few words), nil the house closed or the player let it go
	local function finish(b, how, ok, said, why, fields)
		if m.buy ~= b then return end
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

	-- the purchase open: { id, n, limit, total (once priced), auctionID (a listing), link (its version), state, at }
	function m.Pending() return m.buy end
	-- the house's last refusal of a purchase: { auctionID, id, err, at }
	function m.Refusal() return m.refusal end
	-- true while a press of ours waits for the house's answer (the cancel event fires on purchases too)
	function m.Sending() return m.buy ~= nil and (m.buy.state == "sent" or m.buy.waitReady == true) end

	-- the house's total for this many while the next press would buy them at it
	function m.Quote(id, n, by)
		local b = m.buy
		if b and b.state == "priced" and b.id == id and b.n == n and b.by == by and b.total
			and (b.auctionID or g.ah.GetQuoteDurationRemaining() > 0) then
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

	-- pressed: the press itself asks, and another addon's gate may refuse it then (told why as any
	-- refusal); a page's question (m.Can) never asks the gate: no addon's rule shows on our pages
	-- (the player, 2026-12-06: their trading agent's plans greyed every listing on its character)
	local function can(id, units, total, limit, auction, pressed, opts)
		if not g.open() then return false, "Not here" end
		local b = m.buy
		if (b and b.state == "sent") or (g.busy and g.busy()) or not g.ah.IsThrottledMessageSystemReady() then return false, BUSY end
		if b and (b.state == "asking" or b.state == "looking") and g.clock() - b.at < ASKING then return false, BUSY end
		if opts then
			if opts.mine then return false, opts.mineLabel or "Yours" end
			if opts.highest then return false, opts.highestLabel or "Yours" end
			if opts.isBid then
				if (opts.minBid or 0) <= 0 then return false, "No bids" end
				if total and total < opts.minBid then return false, "Below the minimum bid" end
			end
		end
		if pressed and g.gate then
			local ok, why = g.gate(id, units, limit)
			if not ok then return false, why end
		end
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
	function m.Can(id, units, total, limit, auction, opts) return can(id, units, total, limit, auction, false, opts) end

	local function new(id, n, limit, onDone, hold, state, expect, by)
		m.serial = m.serial + 1
		m.refusal = nil
		local b = { n_ = m.serial, id = id, n = n, limit = limit, onDone = onDone, hold = hold, state = state, at = g.clock(),
			expect = expect, by = by }
		m.buy = b
		return b
	end

	-- the second press: buys what was priced, once, and never without the gold.
	-- auto: the press's own quote answered within its terms. The house is often not ready again the
	-- moment it answers the ask, so that buy waits for the house's ready (or the next tick while the
	-- quote holds) instead of saying Busy and wanting a second press (2026-12-08: every errand buy
	-- needed two presses)
	local function confirm(b, auto)
		if b.total and b.total > g.gold() then
			return refuse(b.by, ("%s costs %s; you have %s."):format(g.name(b.id), g.coins(b.total), g.coins(g.gold())),
				("costs %s, you have %s"):format(g.coins(b.total), g.coins(g.gold())))
		end
		-- sent only into a ready house (listings and commodity confirmations alike)
		if not g.ah.IsThrottledMessageSystemReady() then
			if auto then
				b.waitReady = true
				return
			end
			return refused(b.by, b.id, BUSY)
		end
		b.waitReady = nil
		b.state = "sent"
		step(b, "sent", { total = b.total, auction = b.auctionID })
		if b.auctionID then g.ah.PlaceBid(b.auctionID, b.total) else g.ah.ConfirmCommoditiesPurchase(b.id, b.n) end
		g.send("AH_BUY")
	end

	-- Price n (hold: the quote waits for the next press even under a limit), or Buy what is priced.
	-- expect (with hold): the sum the page showed for that many; a quote no more than it is bought
	-- by this same press (the one Buy of the Buy page), a dearer one is held for the next.
	-- Returns true when something was sent.
	function m.Buy(id, n, limit, onDone, hold, expect)
		if not pressed(id) then return end
		local by = g.by and g.by()
		local quote = m.Quote(id, n, by)
		local ok, why = can(id, n, quote or expect, limit, nil, true)
		if not ok then return refused(by, id, why) end
		local b = m.buy
		if quote then
			if expect and quote > expect then return refused(by, id, "Price changed") end
			confirm(b)
			return true
		end
		if b then m.Cancel("another") end
		if m.Commodity(id) then
			if not g.ah.IsThrottledMessageSystemReady() then return refused(by, id, BUSY) end
			b = new(id, n, limit, onDone, hold, "asking", expect, by)
			step(b, "asked", { limit = limit, expect = expect })
			g.ah.StartCommoditiesPurchase(id, n)
			g.send("AH_BUY")
			return true
		end
		b = new(id, n, limit, onDone, hold, "looking", nil, by)
		step(b, "asked", { limit = limit, search = true })
		g.say(("Looking for %s on the house..."):format(g.name(id)))
		g.search(id, function(rows, why)
			if m.buy ~= b or b.state ~= "looking" then return end
			if not rows then
				return finish(b, "unavailable", false, ("The house did not answer the search for %s; press again."):format(g.name(id)),
					why and "the house did not answer" or "none listed")
			end
			local best
			for _, r in ipairs(rows) do
				if r.auctionID and not r.mine and (not best or r.each < best.each) then best = r end
			end
			if not best then return finish(b, "unavailable", false, ("%s: none listed with a buyout."):format(g.name(b.id)), "none listed") end
			if b.limit and best.each > b.limit then
				return finish(b, "failed", false, ("%s: the cheapest is %s, over your limit of %s; not bought."):format(
					g.name(b.id), g.coins(best.each), g.coins(b.limit)),
					("cheapest %s, limit %s"):format(g.coins(best.each), g.coins(b.limit)))
			end
			b.auctionID, b.total, b.link = best.auctionID, best.each, best.link
			b.state = "priced"
			step(b, "quoted", { total = b.total, auction = b.auctionID, link = b.link })
			g.say(("%s for %s. Press again to buy."):format(b.link or g.name(b.id), g.coins(b.total)))
			g.send("AH_BUY")
		end)
		g.send("AH_BUY")
		return true
	end

	-- one listing at its buyout: one press
	-- (by: who pressed, when the caller here has taken it already: a bid at or over the buyout)
	function m.BuyListing(auctionID, buyout, id, by)
		if not pressed(id) then return end
		by = by or (g.by and g.by())
		local ok, why = can(id, 1, buyout, buyout, auctionID, true)
		if not ok then return refused(by, id, why) end
		-- sent only into a house that takes a message now (one sent into its throttle may be dropped,
		-- and a purchase sent waits on an answer for good): the page's hold waits on it, a press that
		-- meets it sends nothing
		if not g.ah.IsThrottledMessageSystemReady() then return refused(by, id, BUSY) end
		if m.buy then m.Cancel("another") end
		local b = new(id, 1, nil, nil, true, "priced", nil, by)
		b.auctionID, b.total = auctionID, buyout
		confirm(b)
		return true
	end

	-- a bid on one auction: one press (held on the page); at or over its buyout it is that buyout
	function m.Bid(auctionID, amount, id, buyout)
		if not pressed(id) then return end
		local by = g.by and g.by()
		if type(amount) ~= "number" or amount < 1 or amount ~= math.floor(amount) then
			return refuse(by, ("%s: %s is no bid in copper."):format(g.name(id), tostring(amount)), "no bid in copper")
		end
		if buyout and buyout > 0 and amount >= buyout then return m.BuyListing(auctionID, buyout, id, by) end
		local ok, why = can(id, 1, amount, amount, auctionID, true)
		if not ok then return refused(by, id, why) end
		if not g.ah.IsThrottledMessageSystemReady() then return refused(by, id, BUSY) end
		if m.buy then m.Cancel("another") end
		local b = new(id, 1, nil, nil, true, "priced", nil, by)
		b.auctionID, b.total, b.bid = auctionID, amount, true
		confirm(b)
		return true
	end

	-- let the purchase go: a quote held or asked is cancelled at the house (as Blizzard's buy dialog
	-- does when it hides); a press sent is left to the house's answer
	function m.Cancel(why)
		-- a page leaving lets its quote go, no press: never agent code's to call
		if g.agent and g.agent() then return end
		local b = m.buy
		if not b or b.state == "sent" then return end
		if not b.auctionID and b.state ~= "looking" then g.ah.CancelCommoditiesPurchase() end
		finish(b, "cancelled", nil, nil, nil, { why = why })
	end

	-- once a second: an ask out, the page is told (it holds off the next press ASKING seconds); a quote
	-- held, its time out ends it, and the page is told each second
	function m.Tick()
		local b = m.buy
		if b and (b.state == "asking" or b.state == "looking") then return g.send("AH_BUY") end
		if not (b and b.state == "priced" and not b.auctionID) then return end
		if b.waitReady and g.ah.GetQuoteDurationRemaining() > 0 and g.ah.IsThrottledMessageSystemReady() then
			return confirm(b, true)
		end
		if g.ah.GetQuoteDurationRemaining() <= 0 then
			g.ah.CancelCommoditiesPurchase()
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
			if b then finish(b, "closed", nil) end
			return b ~= nil
		end
		if not b then return false end
		if event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
			if b.state == "priced" and b.waitReady and not b.auctionID and g.ah.GetQuoteDurationRemaining() > 0 then
				confirm(b, true)
			end
			return false
		end
		if event == "AUCTION_HOUSE_SHOW_ERROR" then
			m.refusal = { auctionID = b.auctionID, id = b.id, err = a, at = g.clock() }
			finish(b, "refused", false, ("The auction house refused %s x%d (its error %s)."):format(g.name(b.id), b.n, tostring(a)),
				("refused by the house (error %s)"):format(tostring(a)), { err = a })
			return true
		elseif event == "COMMODITY_PRICE_UPDATED" then
			if b.state ~= "asking" and b.state ~= "priced" then return false end
			local total = b_
			if b.limit and total > b.limit * b.n then
				g.ah.CancelCommoditiesPurchase()
				local why = ("%d for %s total, cap %s"):format(b.n, g.coins(total), g.coins(b.limit * b.n))
				finish(b, "failed", false, ("%s: %s; not bought."):format(g.name(b.id), why), why, { total = total })
				return true
			end
			b.total = total
			b.state = "priced"
			step(b, "quoted", { total = total })
			if b.expect and total <= b.expect then
				confirm(b, true)
			elseif b.limit and not b.hold then
				confirm(b, true)
			elseif not b.hold then
				g.say(("%s x%d for %s. Press again to buy."):format(g.name(b.id), b.n, g.coins(total)))
			end
			g.send("AH_BUY")
			return true
		elseif event == "COMMODITY_PRICE_UNAVAILABLE" then
			finish(b, "unavailable", false, ("%s: not %d listed at any price."):format(g.name(b.id), b.n), ("not %d listed"):format(b.n))
			return true
		elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
			if b.auctionID or b.state ~= "sent" then return false end
			g.note("bought", { id = b.id, units = b.n, total = b.total, commodity = true, by = b.by })
			finish(b, "bought", true, ("Bought %s x%d for %s; it comes by mail."):format(g.name(b.id), b.n, g.coins(b.total)))
			return true
		elseif event == "COMMODITY_PURCHASE_FAILED" then
			if b.auctionID or b.state ~= "sent" then return false end
			finish(b, "failed", false, ("Buying %s x%d failed; press Price again for a new price."):format(g.name(b.id), b.n),
				"the house failed it: press again")
			return true
		elseif b.bid and b.state == "sent" and (event == "BID_ADDED" or event == "AUCTION_HOUSE_SHOW_NOTIFICATION"
			and g.bidPlaced and a == g.bidPlaced() or event == "AUCTION_HOUSE_PURCHASE_COMPLETED" and a == b.auctionID) then
			g.note("bid", { id = b.id, total = b.total, auction = b.auctionID, by = b.by })
			finish(b, "bid", true, ("Bid %s on %s."):format(g.coins(b.total), g.name(b.id)))
			return true
		elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
			if not (b.auctionID and b.auctionID == a and b.state == "sent" and not b.bid) then return false end
			g.note("bought", { id = b.id, units = 1, total = b.total, commodity = false, by = b.by, link = b.link, auction = b.auctionID })
			finish(b, "bought", true, ("Bought %s for %s; it comes by mail."):format(b.link or g.name(b.id), g.coins(b.total)))
			return true
		end
		return false
	end

	return m
end
