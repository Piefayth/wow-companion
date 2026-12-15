-- One throttled query at a time. WAIT bounds each queued request and
-- ANSWER each response. Historical and partial observations can inform
-- inspection. Only a complete current view can authorize a listing action.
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
--   rows = { { each, units, mine, owner (a seller's name, when the house gives one), owners (how many
--   sellers), and an item's auctionID, link, left, bid, minBid } ... } cheapest first, bids (an item's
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

-- a look asks for the rest of its rows batch by batch, each only while the throttle is ready, until
-- the house has sent them all; when another query of ours waits (a look, a browse) it ends at the
-- batch it has read and that one goes out (six batches at most had cut a deep ladder short whatever
-- the throttle allowed). One that stopped short says so (look.full false, look.total every unit)
R.ANSWER, R.WAIT, R.FRESH = 5, 10, 60
local LOOK_ROWS = 15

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
	local waiting = {} -- looks (as: R.As) waiting their turn, in the order asked
	local looking = {} -- as -> { item, key, onDone = { fn ... }, sent, got (batches read) }, from asked to ended
	local out          -- the query of ours the house is answering: { look = as, item, key }, { browse = query } or { bids = ask };
	                   -- .more: its next batch is to be asked; .token: the send its answer is awaited for
	local nextBrowse   -- the newest browse asked while another query was out
	local nextBids     -- the bids asked while another query was out: { ids, onDone = { fn ... } }
	local nextOwned
	local draining = {} -- no request ID on late search replies
	local browsed = {} -- itemID -> { up, low, at } this visit
	local current = {} -- only results received since this visit's latest request for each key
	local listed = {}  -- auctionID -> listing terms seen in an item search this visit
	local browsingItem = {} -- itemID -> { fn ... } while LookItem is browsing equipment versions

	-- itemID -> { why, at }: its last look ended with nothing read (unanswered, never sent), until one
	-- reads; a page shows why, and asks again only when the player does (a Sell row re-asked at every
	-- draw stood on "Reading" for good, 2026-12-06)
	local failed = {}
	local function endLook(id, text, l)
		local w = looking[id]
		if not w then return end
		looking[id] = nil
		if not l then
			failed[id] = { why = text, at = g.now() }
			g.send("AH_LOOK", id)
		end
		for i = #waiting, 1, -1 do if waiting[i] == id then table.remove(waiting, i) end end
		for _, fn in ipairs(w.onDone) do
			local ok, err = pcall(fn, text, l)
			if not ok then g.fail(err) end
		end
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

	local pump
	local function superseded(o)
		return o and o.look and (not looking[o.look] or looking[o.look].sent ~= o)
	end
	-- Keep the last observation for history. Only this request's batches can be current.
	local function publish(h, id, l)
		current[id], g.looks(h)[id] = l, l
		g.send("AH_LOOK", id)
	end
	-- a browse ended (whole, unanswered, or refused): what it read joins Browsed() at once, and the bus
	-- says AH_BROWSED once (a batch at a time, every page listing the catalogue was made again at each:
	-- ten loading bars on one shelf, 2026-12-06)
	local function endBrowse(o)
		if o.read then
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
		local fn = o.browse and o.browse.onDone
		if fn then
			local ok, err = pcall(fn, not o.full and "incomplete browse" or nil)
			if not ok then g.fail(err) end
		end
	end
	-- a browse asked and never sent (a newer one asked in its place, the house closed): its asker told
	-- why (onDone's first value)
	local function dropBrowse(q, why)
		if q and q.onDone then
			local ok, err = pcall(q.onDone, why)
			if not ok then g.fail(err) end
		end
	end
	-- a bids query ended: its askers told (why: when it was not answered)
	local function endBids(q, why)
		for _, fn in ipairs(q.onDone) do
			local ok, err = pcall(fn, why)
			if not ok then g.fail(err) end
		end
	end
	local function failedQuery(o, why)
		if not o or superseded(o) then return end
		if o.look then
			current[o.look] = nil
			endLook(o.look, ("LOOK %s: %s"):format(tostring(o.look), why))
		elseif o.bids then endBids(o.bids, why)
		elseif o.owned then
			if g.ownedFailed then g.ownedFailed() end
		else dropBrowse(o.browse, why) end
	end
	local function arm()
		local o, token = out, {}
		o.token = token
		g.after(R.ANSWER, function()
			if out ~= o or o.token ~= token then return end
			out = nil
			if o.look and not o.more then
				draining[o.look] = true
				-- Without a reply ID, a queued replacement cannot disambiguate a late answer.
				if superseded(o) then endLook(o.look, "Previous search timed out. Review again.") end
			end
			failedQuery(o, ("the house did not answer in %d s."):format(R.ANSWER))
			pump()
		end)
	end
	local function sent()
		if not out then return end
		arm()
	end

	local function dispatch()
		if not g.house() or g.agent and g.agent() or g.canRead and not g.canRead()
			or not g.ah.IsThrottledMessageSystemReady() then return end
		if out and out.more and superseded(out) then out = nil end
		-- a browse with a newer one waiting ends at the batch it has read (the place it was asked for
		-- was left), and the newer goes out
		if out and out.browse and out.more and nextBrowse then
			local o = out
			out = nil
			endBrowse(o)
		end
		if out then
			if not out.more then return end
			out.more = nil
			if out.look and out.commodity then g.ah.RequestMoreCommoditySearchResults(out.item)
			elseif out.look then g.ah.RequestMoreItemSearchResults(out.key)
			else g.ah.RequestMoreBrowseResults() end
			return sent()
		end
		if nextOwned then
			out, nextOwned = { owned = true }, nil
			g.ah.QueryOwnedAuctions({})
			return sent()
		end
		if nextBids then
			local q = nextBids
			out, nextBids = { bids = q }, nil
			g.ah.QueryBids({}, q.ids)
			return sent()
		end
		local as = table.remove(waiting, 1)
		if as then
			local w = looking[as]
			out = { look = as, item = w.item, key = w.key }
			w.sent = out
			-- Blizzard_AuctionHouseFrame:RefreshSearchResults, with our exact key and throttle.
			local info = g.ah.HasSearchResults(w.key) and g.ah.GetItemKeyInfo(w.key)
			if not info then
				g.ah.SendSearchQuery(w.key, { { sortOrder = g.order.Price, reverseSort = false } }, true)
			elseif info.isCommodity then
				g.ah.RefreshCommoditySearchResults(w.item)
			else
				g.ah.RefreshItemSearchResults(w.key)
			end
			return sent()
		end
		if nextBrowse then
			local q = nextBrowse
			out, nextBrowse = { browse = q }, nil
			g.ah.SendBrowseQuery({ searchString = q.words or "",
				sorts = { { sortOrder = g.order.Price, reverseSort = false }, { sortOrder = g.order.Name, reverseSort = false } },
				filters = {}, itemClassFilters = q.filters or {} })
			return sent()
		end
	end

	function pump()
		local ok, why = pcall(dispatch)
		if not ok then
			local o = out
			out = nil
			failedQuery(o, "query failed: " .. tostring(why))
			if o then pump() else g.fail(why) end
		end
	end

	-- one item's listings now: onDone(text, look) when the house has answered, or (text) with why not.
	-- key (optional): one version's exact item key (a bag item's), its look kept as R.As(key); else the
	-- item's bare key, kept as its ID
	local AGENT = "the house is asked by our pages alone: agent code asks with `strip --look`"
	local function agents() return g.agent ~= nil and g.agent() end
	-- a look queued: an asker's (m.Look, where agent code is refused), or one already asked, asked again
	-- for the same askers (m.Stale)
	local function request(id, key, as, callbacks)
		local w = { item = id, key = key, onDone = callbacks }
		for aid, entry in pairs(listed) do if entry.as == as then listed[aid] = nil end end
		looking[as], current[as], failed[as] = w, nil, nil
		if draining[as] then return endLook(as, "Waiting for the previous search to finish.") end
		g.after(R.WAIT, function()
			if looking[as] == w and not w.sent then
				endLook(as, ("LOOK %s: not sent within %d s."):format(tostring(as), R.WAIT))
			end
		end)
		if not key then
			return g.loaded(id, function()
				if looking[as] ~= w then return end
				if not g.house() then return endLook(as, ("LOOK %s: the auction house closed first."):format(tostring(as))) end
				w.key = g.ah.MakeItemKey(id)
				waiting[#waiting + 1] = as
				pump()
			end)
		end
		waiting[#waiting + 1] = as
		pump()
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

	-- A full list is an observation. It carries no query serial.
	function m.Owned()
		if agents() or not g.house() or nextOwned or out and out.owned then return end
		local q = {}
		nextOwned = q
		g.after(R.WAIT, function()
			if nextOwned ~= q then return end
			nextOwned = nil
			failedQuery({owned = true}, "Owned query not sent")
		end)
		pump()
	end
	-- The player's bids asked of the house: ids, the auction IDs their bids were last on; onDone(why)
	-- once the list is in (why nil) or with why not. One asked while another waits its turn takes its
	-- place in the line, both askers told.
	function m.Bids(ids, onDone)
		if agents() then
			if onDone then onDone(AGENT) end
			return
		end
		if not g.house() then
			if onDone then onDone("the auction house is closed") end
			return
		end
		if nextBids then
			nextBids.ids = ids
		else
			nextBids = { ids = ids, onDone = {} }
			local q = nextBids
			g.after(R.WAIT, function()
				if nextBids ~= q then return end
				nextBids = nil
				endBids(q, "Bids query not sent")
			end)
		end
		if onDone then nextBids.onDone[#nextBids.onDone + 1] = onDone end
		pump()
	end
	-- a bids query of ours asked and not yet ended (answered, unanswered, not sent, or the house closed)
	local function bidsAsked() return nextBids ~= nil or out ~= nil and out.bids ~= nil end
	-- the bids as last read at a house (default the one open, else the player's faction's): { at, rows }, nil
	-- never read; not full while a query of ours at the house open is still asked
	function m.BidsRead(house)
		local h = house or g.house() or g.home()
		local read = g.bids(h).read
		if not read or h ~= g.house() or not bidsAsked() then return read end
		return { at = read.at, rows = read.rows, full = false }
	end
	local function readBids()
		local rows, me = {}, g.me()
		local n = g.ah.GetNumBids()
		for i = 1, n or 0 do
			local b = g.ah.GetBidInfo(i)
			if b and b.auctionID and b.itemKey and b.itemKey.itemID and b.bidAmount and b.bidder and me then
				rows[#rows + 1] = { auctionID = b.auctionID, id = b.itemKey.itemID, link = b.itemLink, left = b.timeLeft,
					minBid = b.minBid, bid = b.bidAmount, buyout = b.buyoutAmount, mine = b.bidder == me }
			end
		end
		g.bids(g.house()).read = { at = g.now(), rows = rows, full = n == #rows and g.ah.HasFullBidResults() and true or false }
		g.send("AH_BIDS")
	end

	-- every item the house lists for query = { words, filters } (filters: Blizzard's itemClassFilters, a
	-- category's { classID, subClassID, inventoryType } each),
	-- read into Browsed() once it has ended (every batch read, or the batch it had read when a newer browse
	-- was asked); the newest waits while another query of ours is out
	-- onDone (optional): when it has ended, or was never sent
	function m.Browse(query, onDone)
		if agents() then
			if onDone then onDone(AGENT) end
			return
		end
		if not g.house() then
			if onDone then onDone() end
			return
		end
		query.onDone = onDone
		dropBrowse(nextBrowse, "another browse was asked in its place")
		nextBrowse = query
		g.after(R.WAIT, function()
			if nextBrowse ~= query then return end
			nextBrowse = nil
			dropBrowse(query, "Browse not sent")
		end)
		pump()
	end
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
	-- An item's listings now, every version: onDone(look, why) once each version's look has ended, the
	-- look m.FreshItem's (nil when none read), why the first that read nothing said. Equipment
	-- is browsed for by its plain name first; one whose name the game has not sent, or whose
	-- browse was dropped, is not looked at by its bare key alone (that reads its plain version only), and
	-- says why (m.FailedItem)
	local itemFailed = {} -- itemID -> { why, at }: why its versions were not looked at
	function m.LookItem(id, onDone)
		if agents() then return onDone(nil, "LOOK refused: " .. AGENT) end
		if not g.house() then return onDone(nil, "LOOK closed: open the auction house first.") end
		itemFailed[id] = nil
		for as, l in pairs(current) do if l.id == id then current[as] = nil end end
		for aid, entry in pairs(listed) do if entry.id == id then listed[aid] = nil end end
		local function fail(why)
			itemFailed[id] = { why = why, at = g.now() }
			onDone(nil, why)
		end
		local function looks(done)
			local vs = versions(id)
			local left, why = #vs, nil
			for _, v in ipairs(vs) do
				m.Look(id, function(text, l)
					if not l and not why then why = text end
					left = left - 1
					if left == 0 then done(m.FreshItem(id), why) end
				end, v.key)
			end
		end
		local info = g.ah.GetItemKeyInfo(g.ah.MakeItemKey(id))
		if info and info.isEquipment then
			if browsingItem[id] then
				browsingItem[id][#browsingItem[id] + 1] = onDone
				return
			end
			local named = g.plainName(id)
			if not named then return fail(("LOOK %d: its versions not asked: the game has not sent its name yet."):format(id)) end
			local waiters = { onDone }
			browsingItem[id] = waiters
			local function failAll(why)
				itemFailed[id] = { why = why, at = g.now() }
				for _, fn in ipairs(waiters) do
					local ok, err = pcall(fn, nil, why)
					if not ok then g.fail(err) end
				end
			end
			return m.Browse({ words = named, item = id }, function(dropped)
				if browsingItem[id] == waiters then browsingItem[id] = nil end
				if dropped then return failAll(("LOOK %d: its versions not asked: %s."):format(id, dropped)) end
				if not g.house() then return failAll(("LOOK %d: the auction house closed first."):format(id)) end
				looks(function(merged, why)
					for _, fn in ipairs(waiters) do
						local ok, err = pcall(fn, merged, why)
						if not ok then g.fail(err) end
					end
				end)
			end)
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
		if browsingItem[id] or itemFailed[id] then return end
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
		local why
		for _, v in ipairs(versions(id)) do
			local f = failed[v.as]
			if not f then return nil end
			why = why or f
		end
		return why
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
		if not r or r.units ~= 1 or not r.link or m.LookingItem(r.id) or not m.Fresh(r.as) then return end
		local l = m.FreshItem(r.id)
		if l and l.full then return r end
	end
	function m.Unlist(auctionID)
		local prev = listed[auctionID]
		listed[auctionID] = nil
		return prev
	end

	-- Neither a cached book nor an outstanding read predating a changed order can price its successor.
	-- Trade's own, at an answer of the house's (never published): no asker, so it passes no gate, and its
	-- look out is asked again for the same askers (a stack the gate cannot read, in a fight, reads as agent
	-- code; dispatch sends nothing from such a stack, and the look goes out at a later pump or ends unsent)
	function m.Stale(id)
		if not g.house() then return end
		local looks = g.looks(g.house())
		for as, l in pairs(looks) do
			if as == id or type(l) == "table" and l.id == id then looks[as], current[as] = nil, nil end
		end
		for aid, entry in pairs(listed) do
			if entry.id == id then listed[aid] = nil end
		end
		if out and out.item == id and out.look and not superseded(out) then
			local as, w = out.look, looking[out.look]
			-- Retain subscribers. Drain the old wire response before sending their new query.
			request(id, w.key, as, w.onDone)
		end
	end
	-- the newest look (as: an item ID, or a version's R.As) at the house open within `seconds` (default R.FRESH)
	function m.Fresh(as, seconds)
		local l = current[as]
		if l and l.house == g.house() and l.at <= g.now() and g.now() - l.at <= (seconds or R.FRESH) then return l end
	end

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

	local function readLook(event, a)
		local id, l
		local h = g.house()
		local key = type(a) == "table" and R.As(a) or a
		if draining[key] then draining[key] = nil return end
		if superseded(out) and out.look == key then
			out = nil
			return pump()
		end
		if event == "COMMODITY_SEARCH_RESULTS_UPDATED" or event == "COMMODITY_SEARCH_RESULTS_ADDED" then
			id = a
			if not (out and out.look and out.item == id) then return end
			out.commodity = true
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
			l.full = g.ah.HasFullCommoditySearchResults(id)
		else
			id = a and a.itemID
			if not id then return end
			local listAs = R.As(a)
			if not out or out.look ~= listAs then return end
			for aid, entry in pairs(listed) do
				if entry.as == listAs then listed[aid] = nil end
			end
			local n = g.ah.GetNumItemSearchResults(a)
			out.key = a
			l = { id = id, house = h, at = g.now(), commodity = false, rows = {}, bids = {},
				total = g.ah.GetItemSearchResultsQuantity(a), incomplete = not n or nil }
			for i = 1, n or 0 do
				local r = g.ah.GetItemSearchResultInfo(a, i)
				if r and r.auctionID then
					listed[r.auctionID] = { id = id, as = listAs, units = r.quantity, link = r.itemLink, buyout = (r.buyoutAmount or 0) > 0 and r.buyoutAmount or nil,
						minBid = r.minBid, mine = r.containsOwnerItem, bidder = r.bidder }
				end
				-- an auction with no buyout: a bid is the only way to it (Blizzard's bid frame)
				if not (r and r.auctionID and r.quantity and r.quantity > 0 and ((r.buyoutAmount or 0) > 0 or r.minBid)) then
					l.incomplete = true
				elseif (r.buyoutAmount or 0) == 0 then
					l.bids[#l.bids + 1] = { auctionID = r.auctionID, link = r.itemLink, left = r.timeLeft, units = r.quantity,
						bid = r.bidAmount, minBid = r.minBid, bidder = r.bidder, mine = r.containsOwnerItem or false,
						owner = r.owners and r.owners[1] }
				else
					-- one row is a group of like auctions: buyoutAmount is one auction's price and
					-- quantity how many there are (measured 12-02: 3 at 2g19s18c read 21918 / 3)
					l.rows[#l.rows + 1] = { each = r.buyoutAmount, units = r.quantity,
						mine = r.containsOwnerItem or false, auctionID = r.auctionID, link = r.itemLink,
						left = r.timeLeft, bid = r.bidAmount, minBid = r.minBid, bidder = r.bidder,
						owner = r.owners and r.owners[1], owners = r.totalNumberOfOwners }
				end
			end
			table.sort(l.rows, function(x, y) return x.each < y.each end)
			table.sort(l.bids, function(x, y) return x.minBid < y.minBid end)
			l.full = g.ah.HasFullItemSearchResults(a)
		end
		local more = l.full == false and not l.incomplete
		local units = 0
		for _, row in ipairs(l.rows) do units = units + row.units end
		for _, row in ipairs(l.bids or {}) do units = units + row.units end
		if units ~= l.total or l.incomplete then l.full, l.total = false, l.total or units end
		local as = out.look
		local w = looking[as]
		w.l = l
		publish(h, as, l)
		w.got = (w.got or 0) + 1
		-- read on while nothing else of ours waits (the item's own other versions are its: they wait)
		local others = nextBrowse ~= nil or nextOwned ~= nil or nextBids ~= nil
		for _, as2 in ipairs(waiting) do
			if looking[as2] and looking[as2].item ~= w.item then others = true end
		end
		if more and not others then
			out.more = true
			arm()
		else
			out = nil
			endLook(as, m.LookText(l), l)
		end
		pump()
	end

	-- the browse's batches so far (the game's results hold every batch read), kept with the query
	local function readBrowse(o)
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
		o.read = by
	end

	-- the game's events; true when the event answered a query of ours
	function m.Event(event, a)
		if event == "AUCTION_HOUSE_SHOW" then
			wipe(current)
			wipe(browsed)
			wipe(listed)
			wipe(browsingItem)
		elseif event == "AUCTION_HOUSE_CLOSED" then
			wipe(current)
			local o, q, b, owned = out, nextBrowse, nextBids, nextOwned or out and out.owned
			wipe(draining)
			out, nextBrowse, nextBids, nextOwned = nil, nil, nil, nil
			if owned and g.ownedFailed then g.ownedFailed() end
			if o and o.browse then dropBrowse(o.browse, "the auction house closed first") end
			if o and o.bids then endBids(o.bids, "the auction house closed first") end
			if b then endBids(b, "the auction house closed first") end
			dropBrowse(q, "the auction house closed first")
			wipe(browsingItem)
			for as in pairs(looking) do endLook(as, ("LOOK %s: the auction house closed first."):format(tostring(as))) end
			wipe(failed)
			wipe(itemFailed)
			wipe(waiting)
			wipe(browsed)
			wipe(listed)
		elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" or event == "COMMODITY_SEARCH_RESULTS_ADDED"
			or event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED" then
			readLook(event, a)
		elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
			if not (out and out.browse) then return end
			local o = out
			readBrowse(o)
			o.full = g.ah.HasFullBrowseResults()
			if o.full or nextBrowse or nextOwned or nextBids then
				out = nil
				endBrowse(o)
			else
				o.more = true
				arm()
			end
			pump()
		elseif event == "OWNED_AUCTIONS_UPDATED" then
			if not g.house() or nextOwned then return end
			-- Partial results leave the same query and its original timer in place.
			local requested = out and out.owned
			if g.ownedUpdate and not g.ownedUpdate(requested) then return end
			if requested then
				out = nil
				pump()
			end
		elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
			local o = out
			out = nil
			failedQuery(o, "Query dropped")
			pump()
		elseif event == "BIDS_UPDATED" then
			if not g.house() or nextBids then
				if out and out.bids then
					local q = out.bids
					out = nil
					endBids(q, "Superseded")
					pump()
				end
				return
			end
			readBids()
			if out and out.bids then
				local o = out
				out = nil
				endBids(o.bids)
				pump()
			end
		elseif event == "AUCTION_HOUSE_BROWSE_FAILURE" then
			if out and out.browse then
				local o = out
				out = nil
				endBrowse(o)
			end
			pump()
		elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" or event == "PLAYER_REGEN_ENABLED" then
			pump()
		end
	end

	-- The active query and the number of queued looks.
	function m.Out() return out, #waiting end
	return m
end
