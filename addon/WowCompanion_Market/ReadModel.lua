-- The request deadlines bound how long a caller waits for a result. They
-- never release a send. HouseQueue still needs its answer, error or close.
-- A look is the buy search of an item key (Blizzard's refresh when the client holds results): the item's
-- bare key (every listing of an item of no versions; of a random-suffix item, its plain one alone), or
-- the exact key of one version (a bag item's, GetItemKeyFromItem: Sell's) for that version's listings.
-- Each row's link names its version. The sell search Blizzard's Sell tab asks for equipment is never
-- answered on Forever (measured 2026-12-06, sent both ways: the house took it, no results event came,
-- its results empty and never whole), so it is never sent.
-- An item's look (m.LookItem: the Buy page's, a purchase by its ID) is Blizzard's buy flow: each
-- version's key as a browse listed it (equipment is browsed anew by name on each search),
-- a look of each, read together (m.FreshItem): the bare key's look of
-- a random-suffix item read its plain version alone (Spinel Ring, 2026-12-06).
-- The player's bids (m.Bids) are the house's own list of them, Blizzard's Bids tab's one query
-- (QueryBids), sent through the same pump, one query of ours at a time: the auction IDs given with it
-- are those the player's bids were last on (Blizzard's tab passes its own tab's), so an auction the
-- player has been outbid on still comes back, its high bid another's. The game has no next batch of
-- the list to ask for; whether it has it whole it says (HasFullBidResults: full). BIDS_UPDATED says a
-- list is in, asked by us or not, and it is kept as read: g.bids(house).read = { at, full, rows =
-- { { auctionID, id, link, left, minBid, bid (the high bid), buyout, mine (the high bid is the
-- player's) } ... } }, the bus saying AH_BIDS. The first list in while our query is out is its
-- answer for the pump's turn (ours goes out only into a ready throttle); what a list means for a bid
-- never rests on whose answer it was (PurchaseModel's BidEnds reads only what a list names).
-- What was read is kept: each look in g.looks(house)[as] (as: R.As, one name for one version
-- however its key was made; the save, read back by Live at any time with its age), each browse's items
-- for this visit.
--
-- look = { id, house, at, commodity, total (units listed), full (every row the house has was read),
--   rows = { { each, units, mine (no other seller's among them: a commodity's units are split by
--   seller, an item's row is ownRow's), owner (a seller's name, when the house gives one), owners (how
--   many sellers), and an item's auctionID, link, left, bid, minBid } ... } cheapest first, bids (an item's
--   auctions with no buyout: { auctionID, link, left, units, bid (the high bid, nil with none), minBid
--   (the least the next bid may be), bidder, mine, owner } ... }, least next bid first }
--
-- g: ah (C_AuctionHouse), order (Enum.AuctionHouseSortOrder), house() (the house open, nil when
-- closed), home() (the player's faction's house), looks(house) (that house's kept looks), now() (time(),
-- what a look's `at` is), after(s, fn), name(id) (its link, for text), plainName(id) (its
-- plain name, nil while the game has not sent it: what a browse for it searches), coins(copper) (money as the agents
-- read it, Coins.lua's), send(msg) (the bus), fail(err), bids(house) (that house's kept bids), me() (the
-- player's GUID, as the house names a bidder).

local R = {}
WC.ReadModel = R

-- Cheapest first, excluding our own units. Surplus under the maximum
-- average can pay for later units. Cost and reach stop at the order size.
function R.CommodityOrder(rows, wanted, limit)
	local stock, cost, reach, surplus = 0, 0, 0, 0
	for i, r in ipairs(rows) do
		if not r.mine then
			local n = r.units
			if limit then
				local difference = limit - r.each
				if difference < 0 then n = math.min(n, math.floor(surplus / -difference)) end
				surplus = surplus + n * difference
			end
			local take = math.min(n, wanted - stock)
			if take > 0 then cost, reach = cost + take * r.each, i end
			stock = stock + n
			if n < r.units then break end
		end
	end
	return stock, cost, reach
end

-- Seconds allowed for a reply and for dispatch are UI budgets. FRESH is
-- the maximum age of a book used to review a trade.
R.ANSWER, R.WAIT, R.FRESH = 5, 10, 60
local LOOK_ROWS = 15

-- Whether an item's row is the player's (or their account's) alone, as Blizzard's window decides it
-- (AuctionHouseUtil.IsOwnedAuction). Like auctions are one row whoever sells them, and the house does
-- not say how many of a mixed row are the player's: it is a competitor's row, all its units counted.
local function ownRow(r)
	return #r.owners == 1 and (r.containsOwnerItem or r.containsAccountItem)
		or #r.owners == 2 and r.containsOwnerItem and r.containsAccountItem
end

-- what a look of an item key is kept as: the item ID, or "id:suffix" for a random suffix's version
-- (Forever's only versions, Market.lua's scans). A key's level is the item's own, in the game's key by
-- ID once its data is in and in a bag item's alike, so it names no version: kept in the name, one
-- commodity's look by a bag item's key ("12223:5:0") and by its ID were two looks, read back merged
-- (2026-12-09: an hours-old look beside the fresh one, its total doubled)
function R.As(key)
	if (key.itemSuffix or 0) == 0 then return key.itemID end
	return ("%d:%d"):format(key.itemID, key.itemSuffix)
end

local function ago(s)
	if s < 120 then return ("%d s ago"):format(s) end
	if s < 7200 then return ("%d min ago"):format(math.floor(s / 60)) end
	return ("%d h ago"):format(math.floor(s / 3600))
end

function R.New(g)
	local m = {}
	local queue = g.queue
	local looking = {} -- version -> subscribers, including those still loading item data
	local owned
	local browsed = {} -- itemID -> { up, low, at } this visit
	local current = {} -- only results received since this visit's latest request for each key
	local listed = {}  -- auctionID -> listing terms seen in an item search this visit
	local browsingItem = {} -- itemID -> { fn ... } while LookItem is browsing equipment versions

	local function notify(callbacks, ...)
		local first
		for _, fn in ipairs(callbacks) do
			local ok, err = pcall(fn, ...)
			if not ok then first = first or err end
		end
		if first then g.fail(first) end
	end

	-- itemID -> { why, at }: its last look ended with nothing read (unanswered, never sent), until one
	-- reads; a page shows why, and asks again only when the player does (a Sell row re-asked at every
	-- draw stood on "Reading" for good, 2026-12-06)
	local failed = {}
	local function endLook(id, text, l, reason)
		local w = looking[id]
		if not w then return end
		looking[id] = nil
		if not l then
			failed[id] = { why = text, at = g.now() }
			g.send("AH_LOOK", id)
		end
		notify(w.onDone, text, l, reason)
	end

	function m.LookText(l)
		local rows = {}
		for i = 1, math.min(#l.rows, LOOK_ROWS) do
			local r = l.rows[i]
			rows[i] = ("%s x%d%s"):format(g.coins(r.each), r.units, r.mine and " (ours)" or "")
		end
		local bids = {}
		for i = 1, math.min(#(l.bids or {}), LOOK_ROWS) do
			local b = l.bids[i]
			bids[i] = ("next bid %s x%d%s"):format(g.coins(b.minBid), b.units, b.bid and (" (high bid " .. g.coins(b.bid) .. ")") or "")
		end
		return ("LOOK %s %s %d (%s) %s: %d listed, %s; each, cheapest first: %s%s"):format(l.house, date("%m-%d %H:%M:%S", l.at),
			l.id, g.name(l.id), l.commodity and "by quantity" or "single listings", l.total, #l.rows .. " prices",
			#rows > 0 and table.concat(rows, ", ") or (not l.full and "incomplete" or #bids > 0 and "bid only" or "none listed"),
			#bids > 0 and ("; bid only, least next bid first: " .. table.concat(bids, ", ")) or "")
	end

	-- Keep the last observation for history. Only this request's batches can be current.
	local function publish(h, id, l)
		current[id], g.looks(h)[id] = l, l
		g.send("AH_LOOK", id)
	end
	-- Publish a browse once. A failed batch cannot publish the earlier batches.
	local function endBrowse(o, why, reason)
		if not why then
			-- A complete name search can also lose every version of the requested item.
			local item = o.browse.item
			if item and o.full and not o.read[item] then
				o.read[item] = { up = 0, at = g.now(), keys = {} }
			end
			for id, b in pairs(o.read) do
				b.full = o.full
				browsed[id] = b
			end
			g.send("AH_BROWSED")
		end
		o.ended = true
		if not o.full and not why then why, reason = "incomplete browse", "failed" end
		if o.browse.onDone then
			local ok, err = pcall(o.browse.onDone, why, reason)
			if not ok then g.fail(err) end
		end
	end
	-- Readers share the incomplete view until the last caller settles. A
	-- timed-out send still owns its reply, but no longer masks the saved list.
	local pendingLists = {}
	local function mask(h, read)
		pendingLists[h] = read and { at = read.at, rows = read.rows, full = false }
	end
	local function bidsPending()
		local o = queue.Waiting("bids") or queue.Out("bids")
		return o and not o.ended
	end
	local function endBids(q, why)
		if why and not bidsPending() then
			pendingLists[q.house] = nil
			local read = g.bids(q.house).read
			if read and read.full then g.send("AH_BIDS") end
		end
		notify(q.onDone, why)
	end
	local function fail(o, why, reason)
		if o.ended then return end
		o.ended = true
		if o.look then
			if looking[o.look] ~= o then return end
			current[o.look] = nil
			endLook(o.look, ("LOOK %s: %s"):format(tostring(o.look), why), nil, reason)
		elseif o.bids then
			endBids(o.bids, why)
		elseif o == owned then
			owned = nil
			if g.ownedFailed then g.ownedFailed() end
		elseif o.browse then
			endBrowse(o, why, reason)
		end
	end

	-- Retirement precedes publication. After that point no deadline owns
	-- these callers, so a broken client buffer must end them here.
	local function answer(o, event, read, a, full)
		if o then queue.Done(o, event, a) end
		local ok, err = pcall(read, o, a, full)
		if not ok then
			local why = "Cannot read auction results: " .. tostring(err)
			if o and not o.ended then return fail(o, why, "failed") end
			return why
		end
	end

	local function ask(kind, o, run)
		local previous = o.batch
		if previous then
			g.after(R.WAIT, function()
				if o.batch == previous and queue.Remove(o) then fail(o, "Next batch not sent", "unsent") end
			end)
		end
		queue.Add(kind, o, function(ah)
			local batch = {}
			o.batch = batch
			g.after(R.ANSWER, function()
				if o.batch == batch and queue.Out(kind) == o then
					fail(o, ("the house did not answer in %d s. Reopen it if still waiting."):format(R.ANSWER), "unanswered")
				end
			end)
			run(ah, o)
		end, function(why, reason) fail(o, why, reason) end)
	end

	local function wait(o, why)
		g.after(R.WAIT, function()
			if not o.batch and (queue.Remove(o) or o.look and looking[o.look] == o) then fail(o, why, "unsent") end
		end)
	end

	local AGENT = "the house is asked by our pages alone: agent code asks with `strip --look`"
	local function agents() return g.agent ~= nil and g.agent() end
	local function sendLook(ah, w)
		local k = w.key
		local info = ah.HasSearchResults(k) and ah.GetItemKeyInfo(k)
		if not info then
			ah.SendSearchQuery(k, { { sortOrder = g.order.Price, reverseSort = false } }, true)
		elseif info.isCommodity then ah.RefreshCommoditySearchResults(w.item)
		else ah.RefreshItemSearchResults(k) end
	end
	local function request(id, key, as, callbacks)
		local w = { look = as, item = id, key = key, onDone = callbacks }
		for aid, entry in pairs(listed) do if entry.as == as then listed[aid] = nil end end
		looking[as], current[as], failed[as] = w, nil, nil
		wait(w, ("not sent within %d s."):format(R.WAIT))
		if key then return ask("look", w, sendLook) end
		g.loaded(id, function()
			if looking[as] ~= w then return end
			w.key = g.ah.MakeItemKey(id)
			ask("look", w, sendLook)
		end)
	end

	-- the one way an asker reaches a look, joining one out or queuing its own: agent code's is refused
	-- here, whatever called it
	function m.Look(id, onDone, key)
		if agents() then return onDone("LOOK refused: " .. AGENT) end
		if not g.house() then return onDone("LOOK closed: open the auction house first.") end
		-- asked by its ID alone, the key is made once the item's data is in (g.loaded): before, MakeItemKey
		-- gives level 0, which the house did not answer (2026-12-06)
		local as = key and R.As(key) or id
		local w = looking[as]
		if w then return table.insert(w.onDone, onDone) end
		return request(id, key, as, {onDone})
	end

	-- A batch contains only replies to its own requests, never saved observations.
	function m.Read(ids, onDone)
		if agents() then return onDone("LOOK refused: " .. AGENT, true) end
		local lines, left = {}, #ids
		if left == 0 then return onDone("") end
		for i, id in ipairs(ids) do
			m.LookItem(id, function(l, why)
				lines[i] = why or l and m.LookText(l) or "No answer"
				left = left - 1
				if left == 0 then onDone(table.concat(lines, "\n")) end
			end)
		end
	end

	function m.Owned()
		if agents() or not g.house() or owned then return end
		owned = {}
		wait(owned, "Owned query not sent")
		ask("owned", owned, function(ah) ah.QueryOwnedAuctions({}) end)
	end
	-- Coalesce unsent bids reads. A request made after dispatch needs a new answer.
	function m.Bids(ids, onDone)
		local agent, h = agents(), g.house()
		if agent or not h then
			if onDone then onDone(agent and AGENT or "the auction house is closed") end
			return
		end
		local nextBids = queue.Waiting("bids")
		if nextBids then
			nextBids.bids.ids = ids
			if onDone then table.insert(nextBids.bids.onDone, onDone) end
			return
		end
		local b = { house = h, ids = ids, onDone = { onDone } }
		mask(h, g.bids(h).read)
		nextBids = { bids = b }
		wait(nextBids, "Bids query not sent")
		ask("bids", nextBids, function(ah) ah.QueryBids({}, b.ids) end)
	end
	function m.BidsRead(house)
		local h = house or g.house() or g.home()
		return pendingLists[h] or g.bids(h).read
	end
	local function readBids(o)
		local rows, me = {}, g.me()
		local n = g.ah.GetNumBids()
		for i = 1, n or 0 do
			local b = g.ah.GetBidInfo(i)
			if b and b.auctionID and b.itemKey and b.itemKey.itemID and b.bidAmount and b.bidder and me then
				rows[#rows + 1] = { auctionID = b.auctionID, id = b.itemKey.itemID, link = b.itemLink, left = b.timeLeft,
					minBid = b.minBid, bid = b.bidAmount, buyout = b.buyoutAmount, mine = b.bidder == me }
			end
		end
		local list = { at = g.now(), rows = rows, full = n == #rows and g.ah.HasFullBidResults() and true or false }
		local h = g.house()
		g.bids(h).read = list
		mask(h, bidsPending() and list or nil)
		if g.bidsUpdate then g.bidsUpdate(list) end
		g.send("AH_BIDS")
		if o and not o.ended then
			o.ended = true
			endBids(o.bids)
		end
	end
	function m.CheckBids()
		local why = answer(queue.Out("bids"), "BIDS_UPDATED", readBids)
		if why and not (g.bidsUpdate and g.bidsUpdate(nil)) then g.fail(why) end
	end

	-- A partial update still belongs to the outstanding query. If the
	-- completeness check itself is restricted, keep ownership until verified.
	function m.CheckOwned()
		local o = queue.Out("owned")
		local ok, full = pcall(g.ah.HasFullOwnedAuctionResults)
		if not ok then
			full = nil
			-- Even if the caller times out, drain this exact send on wake.
			if o and g.deferred then
				g.deferred(function()
					if queue.Out("owned") ~= o then return end
					m.CheckOwned()
					queue.Pump()
				end)
			end
		end
		if o and full then
			queue.Done(o, "OWNED_AUCTIONS_UPDATED")
			if o == owned then owned = nil end
		end
		if g.ownedUpdate and not (o and o.ended) then g.ownedUpdate(o ~= nil, full) end
	end

	local function pending()
		return owned or queue.Waiting("bids") or queue.Waiting("browse") or queue.Waiting("search")
	end
	-- Each caller keeps its newest query. Blizzard has one browse buffer,
	-- so a new search must also displace any pending continuation.
	local function browse(kind, query, onDone)
		if agents() then
			if onDone then onDone(AGENT) end
			return
		end
		if not g.house() then
			if onDone then onDone() end
			return
		end
		local o = { browse = { item = query.item, onDone = onDone } }
		local previous = queue.Waiting(kind)
		if previous then queue.Remove(previous) end
		local more = queue.Waiting("browse")
		if more and more.read then queue.Remove(more) end
		wait(o, "Browse not sent")
		ask(kind, o, function(ah)
			ah.SendBrowseQuery({ searchString = query.words or "",
				sorts = { { sortOrder = g.order.Price, reverseSort = false }, { sortOrder = g.order.Name, reverseSort = false } },
				filters = {}, itemClassFilters = query.filters or {} })
		end)
		if more and more.read then endBrowse(more) end
		if previous then
			if previous.read then endBrowse(previous)
			else fail(previous, "another browse was asked in its place", "failed") end
		end
	end
	function m.Browse(query, onDone) browse("browse", query, onDone) end
	function m.Search(words, onDone) browse("search", { words = words }, onDone) end
	-- the item keys a browse this visit listed the item under (one a version), nil when none has
	function m.Keys(id)
		local b = g.house() and browsed[id]
		return b and b.full and b.keys
	end
	-- the item's looks: one a version a browse listed ({ as, key }), else the one by its ID ({ as = id })
	local function versions(id)
		local keys = m.Keys(id)
		if not (keys and #keys > 0) then return { { as = id } } end
		local out = {}
		for i, key in ipairs(keys) do out[i] = { as = R.As(key), key = key } end
		return out
	end
	-- Preparation may fail before admission. Only an admitted look
	-- invalidates current listings, including a book held for purchase.
	local itemFailed = {}
	function m.FailItem(id, why)
		itemFailed[id] = { why = why, at = g.now() }
	end
	function m.LookItem(id, onDone, loadedKey)
		if agents() then return onDone(nil, "LOOK refused: " .. AGENT) end
		if not g.house() then return onDone(nil, "LOOK closed: open the auction house first.") end
		local info = g.ah.GetItemKeyInfo(loadedKey or g.ah.MakeItemKey(id))
		itemFailed[id] = nil
		for as, l in pairs(current) do if l.id == id then current[as] = nil end end
		for aid, entry in pairs(listed) do if entry.id == id then listed[aid] = nil end end
		local function looks(done)
			local vs, i = versions(id), 1
			local function received(text, look, reason)
				if not look then return done(nil, text, reason) end
				i = i + 1
				if not vs[i] then return done(m.FreshItem(id), nil, nil) end
				m.Look(id, received, vs[i].key)
			end
			m.Look(id, received, vs[1].key or loadedKey)
		end
		if info and info.isEquipment then
			if browsingItem[id] then
				browsingItem[id][#browsingItem[id] + 1] = onDone
				return
			end
			local waiters = { onDone }
			local function failAll(why, reason)
				m.FailItem(id, why)
				notify(waiters, nil, why, reason)
			end
			local named = g.plainName(id)
			if not named then return failAll(("LOOK %d: its versions not asked: the game has not sent its name yet."):format(id), "failed") end
			browsingItem[id] = waiters
			m.Browse({ words = named, item = id }, function(dropped, reason)
				if browsingItem[id] == waiters then browsingItem[id] = nil end
				if dropped then return failAll(("LOOK %d: its versions not asked: %s."):format(id, dropped), reason) end
				if not g.house() then return failAll(("LOOK %d: the auction house closed first."):format(id), "closed") end
				looks(function(...) notify(waiters, ...) end)
			end)
			return
		end
		looks(onDone)
	end
	-- several versions' looks of an item read together: their rows and bids cheapest first, at the
	-- oldest's time, full only when each was read whole. The aggregate owns its metadata and arrays.
	local function together(id, house, ls)
		local out = { id = id, house = house, rows = {}, bids = {}, commodity = #ls == 1 and ls[1].commodity or false, full = true, total = 0 }
		for _, l in ipairs(ls) do
			out.at = math.min(out.at or l.at, l.at)
			out.full, out.total = out.full and l.full, out.total + (l.total or 0)
			for _, r in ipairs(l.rows or {}) do out.rows[#out.rows + 1] = r end
			for _, b in ipairs(l.bids or {}) do out.bids[#out.bids + 1] = b end
		end
		table.sort(out.rows, function(x, y) return x.each < y.each end)
		table.sort(out.bids, function(x, y) return x.minBid < y.minBid end)
		return out
	end
	-- the item's newest looks within `seconds`, every version's read together as each lands (together;
	-- partial and not full while a version has none yet), nil while none has
	function m.FreshItem(id, seconds)
		if browsingItem[id] then return end
		local got, missing = {}, false
		for _, v in ipairs(versions(id)) do
			local l = m.Fresh(v.as, seconds)
			if l then got[#got + 1] = l else missing = true end
		end
		if #got == 0 then return nil end
		local out = together(id, g.house(), got)
		if missing or not out.full then out.partial, out.full = true, false end
		return out
	end
	-- whether any of the item's version looks (or its initial equipment browse) is in flight
	function m.LookingItem(id)
		if browsingItem[id] then return true end
		for _, v in ipairs(versions(id)) do if m.Looking(v.as) then return true end end
		return false
	end
	function m.FailedItem(id)
		if itemFailed[id] then return itemFailed[id] end
		for _, v in ipairs(versions(id)) do
			if failed[v.as] then return failed[v.as] end
		end
	end
	function m.Browsed() return g.house() and browsed or {} end
	-- (as: an item ID, or a version's R.As) why its last look read nothing ({ why, at }), nil when it
	-- read or none was asked
	function m.Failed(as) return failed[as] end
	-- whether a look of it is in flight (loading, queued, re-queued, or sent)
	function m.Looking(as)
		if as == nil then return next(looking) ~= nil or next(browsingItem) ~= nil end
		return looking[as] ~= nil
	end
	-- whether this visit's item search read that auction (its buyout known as the house holds it now)
	function m.Listed(auctionID)
		local r = listed[auctionID]
		if not r or not r.link or m.LookingItem(r.id) or not m.Fresh(r.as) then return end
		local l = m.FreshItem(r.id)
		if l and l.full then return r end
	end
	function m.Unlist(auctionID)
		listed[auctionID] = nil
	end

	-- A press can change a book between batches. Discard the old batches
	-- and restart on the same key for the original subscribers.
	function m.Stale(id)
		if not g.house() then return end
		local looks = g.looks(g.house())
		for as, l in pairs(looks) do
			if as == id or type(l) == "table" and l.id == id then looks[as], current[as] = nil, nil end
		end
		for aid, entry in pairs(listed) do
			if entry.id == id then listed[aid] = nil end
		end
		for as, w in pairs(looking) do
			if w.item == id and w.batch then
				if queue.Remove(w) then request(id, w.key, as, w.onDone)
				else w.restart = true end
			end
		end
	end
	-- the newest look (as: an item ID, or a version's R.As) at the house open within `seconds` (default R.FRESH)
	function m.Fresh(as, seconds)
		local l = current[as]
		if l and l.house == g.house() and l.at <= g.now() and g.now() - l.at <= (seconds or R.FRESH) then return l end
	end

	-- the newest look kept of one version (as: R.As), whatever its age; nil with none
	function m.Kept(as) return g.looks(g.house() or g.home())[as] end

	-- what our reads hold of an item at a house (default the one open, else the player's faction's),
	-- asking the house nothing: each version's newest look of any age, read together (one version's,
	-- a commodity's, is that look alone), and what a browse this visit said of it
	function m.Live(id, house)
		house = house or g.house() or g.home()
		local found, version = {}, "^" .. id .. ":%d+$"
		for as, l in pairs(g.looks(house)) do
			if as == id or type(as) == "string" and as:find(version) then found[#found + 1] = l end
		end
		local l = #found > 0 and together(id, house, found) or nil
		return l, house == g.house() and browsed[id] or nil, house
	end
	function m.LiveText(id, house)
		local l, b, at = m.Live(id, house)
		local lines = {}
		if l then lines[1] = ("%s (read %s)"):format(m.LookText(l), ago(g.now() - l.at)) end
		if b then
			lines[#lines + 1] = ("BROWSED %s %s %d (%s): %d up, the cheapest %s each (read %s)"):format(at,
				date("%m-%d %H:%M:%S", b.at), id, g.name(id), b.up, b.low and g.coins(b.low) or "unknown", ago(g.now() - b.at))
		end
		if #lines == 0 then lines[1] = ("LIVE %s %d (%s): never read by our pages at this house"):format(at, id, g.name(id)) end
		return table.concat(lines, "\n")
	end

	local function readLook(out, a, full)
		if out.ended then return end
		if out.restart then return request(out.item, out.key, out.look, out.onDone) end
		local id, l
		local h = g.house()
		if type(a) == "number" then
			id = a
			l = { id = id, house = h, at = g.now(), commodity = true, rows = {},
				total = g.ah.GetCommoditySearchResultsQuantity(id) }
			local function add(r, units, mine)
				if units == 0 then return end
				local last = l.rows[#l.rows]
				if last and last.each == r.unitPrice and last.mine == mine then last.units = last.units + units
				else l.rows[#l.rows + 1] = { each = r.unitPrice, units = units, mine = mine,
					owner = r.owners and r.owners[1], owners = r.totalNumberOfOwners } end
			end
			local n = g.ah.GetNumCommoditySearchResults(id)
			if not n then l.incomplete = true end
			for i = 1, n or 0 do
				local r = g.ah.GetCommoditySearchResultInfo(id, i)
				if r and r.unitPrice and r.unitPrice > 0 and r.quantity and r.quantity > 0 and (r.numOwnerItems or 0) >= 0 and (r.numOwnerItems or 0) <= r.quantity then
					local own = r.numOwnerItems or 0
					add(r, r.quantity - own, false)
					add(r, own, true)
				else l.incomplete = true end
			end
			l.full = full or g.ah.HasFullCommoditySearchResults(id)
		else
			id = a and a.itemID
			if not id then return end
			local listAs = R.As(a)
			for aid, entry in pairs(listed) do
				if entry.as == listAs then listed[aid] = nil end
			end
			local n = g.ah.GetNumItemSearchResults(a)
			l = { id = id, house = h, at = g.now(), commodity = false, rows = {}, bids = {},
				total = g.ah.GetItemSearchResultsQuantity(a), incomplete = not n or nil }
			for i = 1, n or 0 do
				local r = g.ah.GetItemSearchResultInfo(a, i)
				local mine = r and ownRow(r)
				if r and r.auctionID then
					listed[r.auctionID] = { id = id, as = listAs, link = r.itemLink, buyout = (r.buyoutAmount or 0) > 0 and r.buyoutAmount or nil,
						minBid = r.minBid, mine = mine, bidder = r.bidder }
				end
				-- an auction with no buyout: a bid is the only way to it (Blizzard's bid frame)
				if not (r and r.auctionID and r.quantity and r.quantity > 0 and ((r.buyoutAmount or 0) > 0 or r.minBid)) then
					l.incomplete = true
				elseif (r.buyoutAmount or 0) == 0 then
					l.bids[#l.bids + 1] = { auctionID = r.auctionID, link = r.itemLink, left = r.timeLeft, units = r.quantity,
						bid = r.bidAmount, minBid = r.minBid, bidder = r.bidder, mine = mine,
						owner = r.owners[1] }
				else
					-- one row is a group of like auctions: buyoutAmount is one auction's price and
					-- quantity how many there are (measured 12-02: 3 at 2g19s18c read 21918 / 3)
					l.rows[#l.rows + 1] = { each = r.buyoutAmount, units = r.quantity,
						mine = mine, auctionID = r.auctionID, link = r.itemLink,
						left = r.timeLeft, bid = r.bidAmount, minBid = r.minBid, bidder = r.bidder,
						owner = r.owners[1], owners = r.totalNumberOfOwners }
				end
			end
			table.sort(l.rows, function(x, y) return x.each < y.each end)
			table.sort(l.bids, function(x, y) return x.minBid < y.minBid end)
			l.full = full or g.ah.HasFullItemSearchResults(a)
		end
		local more = l.full == false and not l.incomplete
		local units = 0
		for _, row in ipairs(l.rows) do units = units + row.units end
		for _, row in ipairs(l.bids or {}) do units = units + row.units end
		if units ~= l.total or l.incomplete then l.full, l.total = false, l.total or units end
		local as = out.look
		-- A complete book never needs to inspect other callers.
		if more then
			if pending() then more = false end
			for _, w in pairs(looking) do if w.item ~= id then more = false break end end
		end
		local text = not more and m.LookText(l)
		publish(h, as, l)
		if text then return endLook(as, text, l) end
		ask("more", out, function(ah)
			-- RequestMore can report a complete book synchronously.
			local requestMore = l.commodity and ah.RequestMoreCommoditySearchResults or ah.RequestMoreItemSearchResults
			if requestMore(a) then answer(out, "full", readLook, a, true) end
		end)
	end

	-- the browse's batches so far (the game's results hold every batch read), kept with the query
	local function readBrowse(o)
		if o.ended then return end
		local by = {}
		for _, r in ipairs(g.ah.GetBrowseResults() or {}) do
			local id = r.itemKey and r.itemKey.itemID
			if id then
				local b = by[id] or { up = 0, at = g.now(), keys = {}, seen = {} }
				by[id] = b
				-- each row an item key: a version of the item, kept once
				local as = R.As(r.itemKey)
				if not b.seen[as] then
					b.seen[as] = true
					b.keys[#b.keys + 1] = r.itemKey
				end
				b.up = b.up + (r.totalQuantity or 0)
				if r.minPrice and r.minPrice > 0 and (not b.low or r.minPrice < b.low) then b.low = r.minPrice end
			end
		end
		o.read, o.full = by, g.ah.HasFullBrowseResults()
		if o.full or pending() then endBrowse(o)
		else ask("browse", o, function(ah) ah.RequestMoreBrowseResults() end) end
	end

	function m.Event(event, a)
		if event == "AUCTION_HOUSE_CLOSED" or event == "AUCTION_HOUSE_SHOW" then
			wipe(current)
			local why = "the auction house closed first"
			for _, kind in ipairs({ "browse", "search", "bids", "owned" }) do
				local o = queue.Out(kind)
				if o then fail(o, why, "closed") end
				local queued = queue.Waiting(kind)
				if queued then fail(queued, why, "closed") end
			end
			for _, w in pairs(looking) do fail(w, why, "closed") end
			wipe(browsingItem)
			wipe(failed)
			wipe(itemFailed)
			wipe(browsed)
			wipe(listed)
		elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" or event == "COMMODITY_SEARCH_RESULTS_ADDED"
			or event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED" then
			local o = queue.Out("look") or queue.Out("more")
			local key = type(a) == "table" and R.As(a) or a
			if o and o.look == key then answer(o, event, readLook, a) end
		elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED"
			or event == "AUCTION_HOUSE_BROWSE_FAILURE" then
			local o = queue.Out("browse") or queue.Out("search")
			if not o then return end
			if event == "AUCTION_HOUSE_BROWSE_FAILURE" then
				queue.Done(o, event)
				return fail(o, "Browse failed", "failed")
			end
			answer(o, event, readBrowse)
		elseif event == "OWNED_AUCTIONS_UPDATED" and g.house() then
			m.CheckOwned()
		elseif event == "BIDS_UPDATED" and g.house() then
			m.CheckBids()
		end
	end

	return m
end
