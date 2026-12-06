-- Reading the house: our looks (one item's listings now) and browses (what it lists for words or a
-- kind), pure (every game call through `g`), so the same code runs in the game and under
-- tools/test_reads.py. The post's and the purchase's sibling (PostModel.lua, PurchaseModel.lua).
--
-- The house's message throttle takes queries one at a time. One the house left unanswered held it,
-- every press at the house refused, until the game was quit (two browses sent from agent code; the
-- same words from an addon's own file were answered in 0.13 s: the auction plan's 8.7). So:
--   * one query of ours is outstanding at a time (a look, a browse, or the next batch of either),
--     each sent only while the throttle is ready; the next goes out when the house answers, or when
--     the throttle says it is ready again;
--   * a query unanswered in ANSWER seconds, or whose next batch could not be asked in that time, ends
--     (a look with what it read), and nothing more is sent until the throttle is ready;
--   * a look the house took none of our queries for WAIT seconds ends, saying so, never sent;
--   * only our files call it: agent code is refused Look, Read and Browse (Sandbox.lua) and asks
--     through the channel's `look` message (Trade.lua), so even its query is sent from a file of ours.
-- A look at equipment (its item key's isEquipment, as Blizzard's Sell tab reads it) asks every version
-- of the item: the sell search, which Blizzard's Sell tab asks for equipment with its suffix and level
-- cleared, "so you can compare to similar items"
-- (AuctionHouseUtil.ConvertItemSellItemKey). The buy search by the bare item ID asks only the version
-- with no suffix: a random-suffix item's look read none of its listings (Spinel Ring, 72 up in the read,
-- "None" live; Celestial Crown's look, 0 listed, 2026-12-06). Each row's link names its version. A look
-- waits until the game has said what its item is (GetItemKeyInfo; ITEM_KEY_ITEM_INFO_RECEIVED), the
-- looks behind it going first.
-- What was read is kept: each look in g.looks(house)[id] (the save, read back by Live at any time
-- with its age), each browse's items for this visit.
--
-- look = { id, house, at, commodity, total (units listed), full (every row the house has was read),
--   rows = { { each, units, mine, owner (a seller's name, when the house gives one), owners (how many
--   sellers), and an item's auctionID, link, left, bid, minBid } ... } cheapest first, bids (an item's
--   auctions with no buyout: { auctionID, link, left, units, bid (the high bid, nil with none), minBid
--   (the least the next bid may be), bidder, mine, owner } ... }, least next bid first }
--
-- g: ah (C_AuctionHouse), order (Enum.AuctionHouseSortOrder), house() (the house open, nil when
-- closed), home() (the player's faction's house), looks(house) (that house's kept looks), now() (time(),
-- what a look's `at` is), clock() (GetTime), after(s, fn), name(id), coins(copper) (money as the agents
-- read it, Ledger.lua's Coins), send(msg) (the bus), fail(err).

local R = {}
WC.ReadModel = R

-- a look asks for the rest of its rows batch by batch, each only while the throttle is ready, until
-- the house has sent them all; when another query of ours waits (a look, a browse) it ends at the
-- batch it has read and that one goes out (six batches at most had cut a deep ladder short whatever
-- the throttle allowed). One that stopped short says so (look.full false, look.total every unit)
R.ANSWER, R.WAIT = 5, 10
local LOOK_ROWS = 15

-- the one way an item's listings are asked (a look, and the purchase's own search, PurchaseModel.lua):
-- equipment by the sell search, every version; anything else by the buy search. Nothing is sent, and
-- false returned, while the game has not said what the item is (GetItemKeyInfo nil: it asks, and says
-- ITEM_KEY_ITEM_INFO_RECEIVED)
-- (the sell search as Blizzard's Sell tab sends it, its owner's auctions not apart: sent with them apart,
-- 2026-12-06, the house took it and answered no results event, HasSearchResults true with none read)
function R.SearchItem(ah, id, sorts, separate)
	local key = ah.MakeItemKey(id)
	local info = ah.GetItemKeyInfo(key)
	if not info then return false end
	if info.isEquipment then ah.SendSellSearchQuery(key, sorts, false)
	else ah.SendSearchQuery(key, sorts, separate) end
	return true
end

local function ago(s)
	if s < 120 then return ("%d s ago"):format(s) end
	if s < 7200 then return ("%d min ago"):format(math.floor(s / 60)) end
	return ("%d h ago"):format(math.floor(s / 3600))
end

function R.New(g)
	local m = {}
	local waiting = {} -- itemIDs whose looks wait their turn, in the order asked
	local looking = {} -- itemID -> { onDone = { fn ... }, sent, got (batches read) }, from asked to ended
	local out          -- the query of ours the house is answering: { look = id, key } or { browse = query };
	                   -- .more: its next batch is to be asked; .token: the send its answer is awaited for
	local nextBrowse   -- the newest browse asked while another query was out
	local browsed = {} -- itemID -> { up, low, at } this visit
	local moved = -math.huge -- g.clock() when a query of ours last went out or was answered

	-- itemID -> { why, at }: its last look ended with nothing read (unanswered, never sent), until one
	-- reads; a page shows why, and asks again only when the player does (a Sell row re-asked at every
	-- draw stood on "Reading" for good, 2026-12-06)
	local failed = {}
	local function endLook(id, text, l)
		local w = looking[id]
		if not w then return end
		looking[id] = nil
		if w.got then failed[id] = nil else failed[id] = { why = text, at = g.now() } end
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
			#rows > 0 and table.concat(rows, ", ") or "none listed",
			#bids > 0 and ("; bid only, least next bid first: " .. table.concat(bids, ", ")) or "")
	end

	local pump
	-- a look read is the item's look (Fresh, Live), and the bus says AH_LOOK. A look of an item none is
	-- held for is the item's at each batch, so a page fills batch by batch; one asked again over a look
	-- held stands aside until it ends, the one held shown whole meanwhile (a page shrank to one batch and
	-- grew back), m.Looking(id) saying the read is under way
	local function publish(h, id, l)
		g.looks(h)[id] = l
		g.send("AH_LOOK", id)
	end
	-- a browse ended (whole, unanswered, or refused): what it read joins Browsed() at once, and the bus
	-- says AH_BROWSED once (a batch at a time, every page listing the catalogue was made again at each:
	-- ten loading bars on one shelf, 2026-12-06)
	local function endBrowse(o)
		if not o.read then return end
		for id, b in pairs(o.read) do browsed[id] = b end
		g.send("AH_BROWSED")
	end
	-- the query out: unanswered (or its next batch unsent) in ANSWER seconds it ends, a look with what it
	-- read, and the next waits for the throttle
	local function arm()
		local o, token = out, {}
		o.token = token
		g.after(R.ANSWER, function()
			if out ~= o or o.token ~= token then return end
			out = nil
			if o.look then
				local w = looking[o.look]
				local l = w and w.l
				if l and w.over then publish(g.house(), o.look, l) end
				endLook(o.look, l and m.LookText(l)
					or ("LOOK %d: the house did not answer in %d s."):format(o.look, R.ANSWER), l)
			else
				endBrowse(o)
			end
			pump()
		end)
	end
	local function sent()
		moved = g.clock()
		arm()
	end

	function pump()
		if not g.house() or not g.ah.IsThrottledMessageSystemReady() then return end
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
			if out.look and out.commodity then g.ah.RequestMoreCommoditySearchResults(out.look)
			elseif out.look then g.ah.RequestMoreItemSearchResults(out.key)
			else g.ah.RequestMoreBrowseResults() end
			return sent()
		end
		-- the first look waiting whose item the game has said what it is
		for i, id in ipairs(waiting) do
			if R.SearchItem(g.ah, id, { { sortOrder = g.order.Price, reverseSort = false } }, true) then
				table.remove(waiting, i)
				out = { look = id }
				looking[id].sent = true
				return sent()
			end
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

	-- one item's listings now: onDone(text, look) when the house has answered, or (text) with why not
	function m.Look(id, onDone)
		if not g.house() then return onDone("LOOK closed: open the auction house first.") end
		local w = looking[id]
		if w then return table.insert(w.onDone, onDone) end
		w = { onDone = { onDone } }
		looking[id] = w
		waiting[#waiting + 1] = id
		local function wait()
			g.after(R.WAIT, function()
				if looking[id] ~= w or w.sent then return end
				if not g.ah.GetItemKeyInfo(g.ah.MakeItemKey(id)) then
					return endLook(id, ("LOOK %d: not asked: the game did not say what the item is in %d s."):format(id, R.WAIT))
				end
				if g.clock() - moved < R.WAIT then return wait() end
				endLook(id, ("LOOK %d: not asked: the house took none of our queries for %d s (its throttle not ready)."):format(id, R.WAIT))
			end)
		end
		wait()
		pump()
	end

	-- several items looked at, then onDone(text): for each, what our reads hold of it (Live), after why
	-- its look failed when it did; one text, a line each, in the order asked
	function m.Read(ids, onDone)
		local whys, left = {}, #ids
		local function done()
			local lines = {}
			for i, id in ipairs(ids) do
				if whys[i] then lines[#lines + 1] = whys[i] end
				lines[#lines + 1] = m.LiveText(id)
			end
			onDone(table.concat(lines, "\n"))
		end
		if left == 0 then return done() end
		for i, id in ipairs(ids) do
			m.Look(id, function(text, l)
				if not l then whys[i] = text end
				left = left - 1
				if left == 0 then done() end
			end)
		end
	end

	-- every item the house lists for query = { words, filters } (filters: Blizzard's itemClassFilters, a
	-- category's { classID, subClassID, inventoryType } each),
	-- read into Browsed() once it has ended (every batch read, or the batch it had read when a newer browse
	-- was asked); the newest waits while another query of ours is out
	function m.Browse(query)
		if not g.house() then return end
		nextBrowse = query
		pump()
	end
	function m.Browsed() return g.house() and browsed or {} end
	-- why the item's last look read nothing ({ why, at }), nil when it read or none was asked
	function m.Failed(id) return failed[id] end
	-- whether a look of the item is being read now (sent, not yet ended)
	function m.Looking(id)
		local w = looking[id]
		return w ~= nil and w.sent == true
	end

	-- a look is no longer what the house holds once a purchase, post or cancel of ours changed it: it
	-- is dropped, and the page showing it asks again (a bought listing stood on the Buy page for a
	-- minute, and a second press on it was answered "gone", 2026-12-05)
	function m.Stale(id)
		if g.house() then g.looks(g.house())[id] = nil end
	end
	-- the newest look at the house open within `seconds` (default 180)
	function m.Fresh(id, seconds)
		if not g.house() then return end
		local l = g.looks(g.house())[id]
		if l and g.now() - l.at <= (seconds or 180) then return l end
	end

	-- what our reads hold of an item at a house (default the one open, else the player's faction's),
	-- asking the house nothing: its newest look, of any age, and what a browse this visit said of it
	function m.Live(id, house)
		house = house or g.house() or g.home()
		return g.looks(house)[id], house == g.house() and browsed[id] or nil, house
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
		if event == "COMMODITY_SEARCH_RESULTS_UPDATED" or event == "COMMODITY_SEARCH_RESULTS_ADDED" then
			id = a
			if not (out and out.look == id) then return end
			out.commodity = true
			l = { id = id, house = h, at = g.now(), commodity = true, rows = {},
				total = g.ah.GetCommoditySearchResultsQuantity(id) or 0 }
			for i = 1, g.ah.GetNumCommoditySearchResults(id) do
				local r = g.ah.GetCommoditySearchResultInfo(id, i)
				if r and r.unitPrice then
					local last = l.rows[#l.rows]
					local mine = (r.numOwnerItems or 0) > 0 or r.containsOwnerItem or false
					if last and last.each == r.unitPrice and last.mine == mine then last.units = last.units + r.quantity
					else l.rows[#l.rows + 1] = { each = r.unitPrice, units = r.quantity, mine = mine,
						owner = r.owners and r.owners[1], owners = r.totalNumberOfOwners } end
				end
			end
			l.full = g.ah.HasFullCommoditySearchResults(id)
		else
			id = a and a.itemID
			if not (id and out and out.look == id) then return end
			out.key = a
			l = { id = id, house = h, at = g.now(), commodity = false, rows = {}, bids = {},
				total = g.ah.GetItemSearchResultsQuantity(a) or 0 }
			for i = 1, g.ah.GetNumItemSearchResults(a) do
				local r = g.ah.GetItemSearchResultInfo(a, i)
				-- an auction with no buyout: a bid is the only way to it (Blizzard's bid frame)
				if r and (r.buyoutAmount or 0) == 0 and r.minBid and (r.quantity or 0) > 0 then
					l.bids[#l.bids + 1] = { auctionID = r.auctionID, link = r.itemLink, left = r.timeLeft, units = r.quantity,
						bid = r.bidAmount, minBid = r.minBid, bidder = r.bidder, mine = r.containsOwnerItem or false,
						owner = r.owners and r.owners[1] }
				elseif r and r.buyoutAmount and (r.quantity or 0) > 0 then
					-- one row is a group of like auctions: buyoutAmount is one auction's price and
					-- quantity how many there are (measured 12-02: 3 at 2g19s18c read 21918 / 3)
					l.rows[#l.rows + 1] = { each = r.buyoutAmount, units = r.quantity,
						mine = r.containsOwnerItem or false, auctionID = r.auctionID, link = r.itemLink,
						left = r.timeLeft, bid = r.bidAmount, minBid = r.minBid,
						owner = r.owners and r.owners[1], owners = r.totalNumberOfOwners }
				end
			end
			table.sort(l.rows, function(x, y) return x.each < y.each end)
			table.sort(l.bids, function(x, y) return x.minBid < y.minBid end)
			l.full = g.ah.HasFullItemSearchResults(a)
		end
		local w = looking[id]
		if w.over == nil then w.over = g.looks(h)[id] ~= nil end
		w.l = l
		if not w.over then publish(h, id, l) end
		moved = g.clock()
		w.got = (w.got or 0) + 1
		if not l.full and #waiting == 0 and not nextBrowse then
			out.more = true
			arm()
		else
			out = nil
			if w.over then publish(h, id, l) end
			endLook(id, m.LookText(l), l)
		end
		pump()
	end

	-- the browse's batches so far (the game's results hold every batch read), kept with the query
	local function readBrowse(o)
		local by = {}
		for _, r in ipairs(g.ah.GetBrowseResults() or {}) do
			local id = r.itemKey and r.itemKey.itemID
			if id then
				local b = by[id] or { up = 0, at = g.now() }
				by[id] = b
				b.up = b.up + (r.totalQuantity or 0)
				if r.minPrice and r.minPrice > 0 and (not b.low or r.minPrice < b.low) then b.low = r.minPrice end
			end
		end
		o.read = by
	end

	-- the game's events; true when the event answered a query of ours
	function m.Event(event, a)
		if event == "AUCTION_HOUSE_SHOW" then
			wipe(browsed)
		elseif event == "AUCTION_HOUSE_CLOSED" then
			out, nextBrowse = nil, nil
			wipe(failed)
			for id in pairs(looking) do endLook(id, ("LOOK %d: the auction house closed first."):format(id)) end
			wipe(waiting)
			wipe(browsed)
		elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" or event == "COMMODITY_SEARCH_RESULTS_ADDED"
			or event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED" then
			readLook(event, a)
		elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
			if not (out and out.browse) then return end
			local o = out
			readBrowse(o)
			moved = g.clock()
			if g.ah.HasFullBrowseResults() or nextBrowse then
				out = nil
				endBrowse(o)
			else
				o.more = true
				arm()
			end
			pump()
		elseif event == "AUCTION_HOUSE_BROWSE_FAILURE" then
			if out and out.browse then
				local o = out
				out = nil
				endBrowse(o)
			end
			pump()
		elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" or event == "ITEM_KEY_ITEM_INFO_RECEIVED" then
			pump()
		end
	end

	-- for the tests: the query of ours outstanding, and the looks waiting
	function m.Out() return out, #waiting end
	return m
end
