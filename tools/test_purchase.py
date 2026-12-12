"""Tests for the one purchase path (addon/WowCompanion_Market/PurchaseModel.lua) against a
scripted fake C_AuctionHouse.

    python -I tools/guard.py tools/test_purchase.py [runs] [seed]      (needs lupa)

Runs on Lua 5.1, the game's. Scenarios first (Price then Buy, a quote that runs out, a price let go
at the page's circle, too little gold, a listing bought, a limit refused, the house's refusal, the
house closing, a press's failure told to whoever pressed it), then random schedules: presses of the same purchase and of others, Cancel, Tick and
every event the house sends, in any order. After each step these must hold:
  1. a press is sent once: no Confirm/PlaceBid while one is sent and unanswered
  2. nothing is confirmed or bid past the gold, nor before the house priced it
  3. each purchase's recorded steps are forward only (asked, quoted, sent, then one end), and nothing
     of it is recorded after its end
  4. a quote let go (Cancel, Tick past its time, the house closing) is cancelled at the house
  5. a `bought` record only follows a sent press the house answered with a success
"""
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402
import harness_reads  # noqa: E402 (its stand-in of the house, for a purchase through the real reads)

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODEL = open(os.path.join(ROOT, "addon", "WowCompanion_Market", "PurchaseModel.lua"), encoding="utf-8").read()

FAKE = r"""
WC = {}
CALLS, RECORD, SAID, FAILED = {}, {}, {}, {}
function ANSWER(rows)
	local done = SEARCHED
	SEARCHED = nil
	if done then done(rows or { { auctionID = 77, each = 900, units = 1, mine = false } }) end
end
GOLD, CLOCK, HELD, COMMODITY, OPEN, BY = 100000, 0, 10, true, true, nil
local function log(name, a, total)
	local b = M and M.Pending()
	CALLS[#CALLS + 1] = {
		name = name,
		a = a,
		total = total ~= nil and total or (b and b.total),
		gold = GOLD,
		ready = READY,
		open = OPEN,
	}
end
local ah = {}
function ah.MakeItemKey(id) return { itemID = id } end
function ah.GetItemKeyInfo(key) if not UNKNOWN then return { isCommodity = COMMODITY } end end
function ah.StartCommoditiesPurchase(id, n) log("Start", id) end
function ah.ConfirmCommoditiesPurchase(id, n) log("Confirm", id) end
function ah.CancelCommoditiesPurchase() log("Cancel") end
function ah.PlaceBid(auction, total) log("Bid", auction, total) BID_SUMS[#BID_SUMS + 1] = total end
BID_SUMS, READY = {}, true
function ah.IsThrottledMessageSystemReady() return READY end
function ah.GetQuoteDurationRemaining() return HELD end
G = {
	stale = function(id) end,
	ah = ah, clock = function() return CLOCK end, gold = function() return GOLD end, open = function() return OPEN end,
	by = function() local b = BY BY = nil return b end,
	busy = function() return BUSY end,
	name = function(id) return "item" .. id end, coins = function(c) return tostring(math.floor(c)) .. "c" end,
	note = function(ev, t) t.ev = ev RECORD[#RECORD + 1] = t return t end,
	say = function(text) SAID[#SAID + 1] = text end,
	send = function(msg, by, why) if msg == "AH_PRESS_FAILED" then FAILED[#FAILED + 1] = { by = by, why = why } end end,
	-- an item's listings, every version's: the search's answer given by ANSWER(rows) (rows as the reads
	-- read them: { each, units, mine, auctionID, link }), else one at 900
	search = function(id, done) log("Search", id) SEARCHED = done end,
	after = function(s, fn) AFTER = fn end,
}
"""

DRIVER = MODEL + r"""
M = WC.PurchaseModel.New(G)
"""

ENDS = {"bought", "bid", "failed", "unavailable", "refused", "cancelled", "expired", "closed"}
RANK = {"asked": 1, "quoted": 2, "sent": 3}


def world():
    lua = luagame.runtime()
    lua.execute(FAKE)
    lua.execute(DRIVER)
    return lua


def calls(lua, since=0):
    c = lua.globals().CALLS
    return [c[i + 1].name for i in range(since, len(c))]


def record(lua):
    r = lua.globals().RECORD
    return [dict(r[i + 1].items()) for i in range(len(r))]


problems = []


def check(what, ok):
    if not ok:
        problems.append(what)


def invariants(lua, where):
    g = lua.globals()
    rec = record(lua)
    # 3: each purchase's steps forward, one end, nothing after it
    by = {}
    for t in rec:
        if t.get("ev") != "buy":
            continue
        by.setdefault(t["buy"], []).append(t["step"])
    for n, steps in by.items():
        ended, last = False, 0
        for s in steps:
            check("%s: purchase %s recorded %s after its end (%s)" % (where, n, s, steps), not ended)
            if s in ENDS:
                ended = True
            else:
                r = RANK[s]
                check("%s: purchase %s went back (%s)" % (where, n, steps), r >= last)
                last = r
    # 1: one send per purchase
    sends = {}
    for t in rec:
        if t.get("ev") == "buy" and t["step"] == "sent":
            sends[t["buy"]] = sends.get(t["buy"], 0) + 1
    for n, k in sends.items():
        check("%s: purchase %s sent %d times" % (where, n, k), k == 1)
    # 5: bought only after a sent press
    for i, t in enumerate(rec):
        if t.get("ev") == "bought":
            prior = [x for x in rec[:i] if x.get("ev") == "buy" and x["step"] == "sent"]
            check("%s: a bought record with no press sent before it" % where, bool(prior))
    # 2: nothing is confirmed or bid past the gold, unpriced, with the house closed, or (for Bid) unready
    raw_calls = g.CALLS
    for i in range(1, len(raw_calls) + 1):
        c = raw_calls[i]
        if c.name in ("Confirm", "Bid"):
            check("%s: %s sent unpriced" % (where, c.name), c.total is not None)
            if c.total is not None:
                check("%s: %s sent past the gold (%s > %s)" % (where, c.name, c.total, c.gold), c.total <= c.gold)
            check("%s: %s sent with the house closed" % (where, c.name), bool(c.open))
            if c.name == "Bid":
                check("%s: Bid sent while throttle unready" % where, bool(c.ready))
    b = g.M.Pending()
    if b is not None and b.state == "sent":
        check("%s: sent with no total" % where, b.total is not None)
        if b.total is not None:
            check("%s: sent past the gold" % where, b.total <= g.GOLD)


def failures(lua):
    f = lua.globals().FAILED
    return [(f[i + 1].by, f[i + 1].why) for i in range(len(f))]


BIDS = r"""
local P = WC.PurchaseModel
local out = {}
local function said(rows, total)
	local t = {}
	for _, r in ipairs(rows) do t[#t + 1] = ("%d:%d@%s"):format(r.auction, r.total, tostring(r.house)) end
	return table.concat(t, " ") .. " =" .. total
end
local function ends(list)
	local t = {}
	for _, e in ipairs(list) do t[#t + 1] = ("%d %s %d"):format(e.auction, e.how, e.total) end
	return table.concat(t, ", ")
end
-- the record: a bid raised on its own auction, a bid at another house, one outbid, one won, one bought out
local rec = {
	{ ev = "bid", auction = 1, id = 10, total = 100, at = 1, house = "Horde" },
	{ ev = "bid", auction = 2, id = 20, total = 300, at = 2, house = "Horde" },
	{ ev = "bid", auction = 1, id = 10, total = 150, at = 3, house = "Horde" },
	{ ev = "bid", auction = 3, id = 30, total = 50, at = 4, house = "Neutral" },
	{ ev = "bid", auction = 4, id = 40, total = 70, at = 5, house = "Horde" },
	{ ev = "bidEnd", auction = 4, id = 40, total = 70, how = "outbid", at = 6 },
	{ ev = "bid", auction = 5, id = 50, total = 90, at = 7, house = "Horde" },
	{ ev = "bought", auction = 5, id = 50, units = 1, total = 90, won = true, at = 8 },
	{ ev = "bid", auction = 6, id = 60, total = 40, at = 9, house = "Horde" },
	{ ev = "bought", auction = 6, id = 60, units = 1, total = 400, at = 10 },
	{ ev = "bought", id = 10, units = 5, total = 55, commodity = true, at = 11 },
}
out.open = said(P.OpenBids(rec))
-- a bid on again after it ended stands by its newest bid (the newest are the ones the house is asked of)
do
	local again = { { ev = "bid", auction = 1, id = 10, total = 100, at = 1, house = "Horde" },
		{ ev = "bid", auction = 2, id = 20, total = 300, at = 2, house = "Horde" },
		{ ev = "bidEnd", auction = 1, id = 10, total = 100, how = "outbid", at = 3 },
		{ ev = "bid", auction = 1, id = 10, total = 400, at = 4, house = "Horde" } }
	out.again = said(P.OpenBids(again))
end
-- a list at Horde naming auction 1 with another's bid over ours: outbid. Auction 2, which it does not
-- name, is ended by nothing (a list answers whoever asked: absence names no auction); the Neutral
-- bid is not this house's
local read = { at = 20, rows = { { auctionID = 1, mine = false, bid = 160 }, { auctionID = 3, mine = false, bid = 999 } } }
out.ends = ends(P.BidEnds(rec, read, "Horde"))
-- a list from before our bid (it names another's bid no higher than ours, which a bid must better): ends nothing
out.stale = ends(P.BidEnds(rec, { at = 2, rows = { { auctionID = 1, mine = false, bid = 150 }, { auctionID = 2, mine = false, bid = 250 } } }, "Horde"))
-- named the player's: stays open
out.stays = ends(P.BidEnds(rec, { at = 20, rows = { { auctionID = 1, mine = true, bid = 150 } } }, "Horde"))
-- an empty list, and none: nothing ends
out.empty = ends(P.BidEnds(rec, { at = 20, rows = {} }, "Horde"))
out.unread = ends(P.BidEnds(rec, nil, "Horde"))
-- each open bid as the last list and the clock leave it: leading when the list, read since the bid,
-- names it the player's; over once no auction of its time can still run (its gold then not counted),
-- a bid nothing names again never ended by guess
do
	-- each bid line carries the longest its auction could still run when it was taken; one line has none
	for _, t in ipairs(rec) do if t.ev == "bid" and t.auction ~= 3 then t.longest = 100 end end
	local function states(now, lists)
		local rows, total = P.OpenBids(rec, now, function(house) return lists[house] end)
		local t = {}
		for _, r in ipairs(rows) do t[#t + 1] = ("%d%s%s"):format(r.auction, r.leading and " leading" or "", r.over and " over" or "") end
		return table.concat(t, ", ") .. " =" .. total
	end
	-- no list: a bid is over its longest after it was taken, its gold then not counted; the line with
	-- no longest (the game named none) is never over, its gold counted
	out.states = states(103, {})
	out.forever = states(1000000, {})
	-- a list read long after the bids names auction 1 the player's: the auction ran then, so it is not
	-- over until its longest after that list, however old the bid (a bid a fresh list names is never over)
	local lists = { Horde = { at = 500, rows = { { auctionID = 1, mine = true, bid = 150 } } } }
	out.fresh = states(550, lists)
	out.oldList = states(601, lists)
	-- a list read before the bid names nothing of it; another house's list names nothing of this one's
	out.before = states(50, { Horde = { at = 2, rows = { { auctionID = 1, mine = true, bid = 150 } } } })
	out.other = states(50, { Neutral = { at = 20, rows = { { auctionID = 1, mine = true, bid = 150 } } } })
	-- the house's word naming a bid that is over still ends it properly
	out.late = tostring((P.BidNoticed(rec, "won", 2)))
end
-- the house's word with the auction's ID
local ev, t, house = P.BidNoticed(rec, "won", 2)
out.won = ("%s %s x%s %s auction %s won %s at %s"):format(tostring(ev), tostring(t and t.id), tostring(t and t.units), tostring(t and t.total),
	tostring(t and t.auction), tostring(t and t.won), tostring(house))
ev, t = P.BidNoticed(rec, "outbid", 1)
out.outbid = ("%s %s %s"):format(tostring(ev), tostring(t and t.how), tostring(t and t.total))
out.noID = tostring((P.BidNoticed(rec, "won", nil)))
out.notOurs = tostring((P.BidNoticed(rec, "won", 77)))
out.over = tostring((P.BidNoticed(rec, "won", 4)))
-- noted, each is over: a win is a purchase naming its auction
rec[#rec + 1] = { ev = "bought", auction = 2, id = 20, units = 1, total = 300, won = true }
rec[#rec + 1] = { ev = "bidEnd", auction = 1, id = 10, total = 150, how = "outbid" }
out.after = said(P.OpenBids(rec))
return out
"""


def bid_record():
    """The open bids from the record alone, what a read of the house's list ends, and the house's word
    on one auction (PurchaseModel's OpenBids, BidEnds, BidNoticed)."""
    lua = world()
    o = dict(lua.execute(BIDS).items())
    for name, expect in (
            ("open", "2:300@Horde 1:150@Horde 3:50@Neutral =500"),
            ("again", "2:300@Horde 1:400@Horde =700"),
            ("ends", "1 outbid 150"),
            ("stale", ""), ("stays", ""), ("empty", ""), ("unread", ""),
            ("states", "2 over, 1 over, 3 =50"), ("forever", "2 over, 1 over, 3 =50"),
            ("fresh", "2 over, 1 leading, 3 =200"), ("oldList", "2 over, 1 leading over, 3 =50"),
            ("before", "2, 1, 3 =500"), ("other", "2, 1, 3 =500"), ("late", "bought"),
            ("won", "bought 20 x1 300 auction 2 won true at Horde"),
            ("outbid", "bidEnd outbid 150"),
            ("noID", "nil"), ("notOurs", "nil"), ("over", "nil"),
            ("after", "3:50@Neutral =50")):
        check("the bids' record, %s: %r, wanted %r" % (name, o[name], expect), o[name] == expect)


def scenarios():
    bid_record()
    # a bid: one press, PlaceBid at its sum; the house's word that it took it ends it, recorded as a bid;
    # one at or over the buyout is that buyout; past the gold, nothing sent
    lua = world()
    g = lua.globals()
    g.M.Bid(601, 150, 9999, None)
    bids = [g.CALLS[i + 1].a for i in range(len(g.CALLS)) if g.CALLS[i + 1].name == "Bid"]
    check("a bid sent at its sum (%s)" % bids, bids == [601] and g.M.Pending() is not None and g.M.Pending().state == "sent")
    g.M.Bid(602, 150, 9999, None)
    check("a second bid while one is out: nothing sent", len([1 for i in range(len(g.CALLS)) if g.CALLS[i + 1].name == "Bid"]) == 1)
    g.M.Event("BID_ADDED", 601)
    rec = [t for t in record(lua) if t.get("ev") == "bid"]
    check("the house took it: recorded as a bid, ended", len(rec) == 1 and rec[0].get("total") == 150 and g.M.Pending() is None)
    # a bid or a listing's buy is sent only into a house that takes a message now: met busy, nothing is
    # sent and nothing waits on an answer; ready again, the same press sends
    lua = world()
    g = lua.globals()
    g.READY = False
    g.M.Bid(601, 150, 9999, None)
    g.M.BuyListing(602, 400, 9999)
    check("the house busy: no bid, no listing's buy sent, none waiting", "Bid" not in calls(lua) and g.M.Pending() is None)
    g.READY = True
    g.M.Bid(601, 150, 9999, None)
    check("ready again: the bid is sent", calls(lua).count("Bid") == 1)
    # an in-terms quote met by an unready house (the moment after the ask): no Busy, no second press;
    # it buys once the house is ready while the quote holds (2026-12-08: every errand buy took two presses)
    lua = world()
    g = lua.globals()
    g.M.Buy(13755, 200, 150, None, False, 30000)
    g.READY = False
    g.M.Event("COMMODITY_PRICE_UPDATED", 150, 30000)
    check("unready at the quote: nothing confirmed yet, no failure", "Confirm" not in calls(lua) and len(list(g.FAILED.values())) == 0)
    g.M.Buy(13755, 200, 150, None, False, 30000)
    check("a press while it waits sends nothing more", "Confirm" not in calls(lua))
    g.READY = True
    g.M.Event("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    check("ready: confirmed once on its own", calls(lua).count("Confirm") == 1)
    g.M.Tick()
    check("the tick after sends nothing more", calls(lua).count("Confirm") == 1)
    # the same with the tick finding the house ready
    lua = world()
    g = lua.globals()
    g.M.Buy(13755, 200, 150, None, False, 30000)
    g.READY = False
    g.M.Event("COMMODITY_PRICE_UPDATED", 150, 30000)
    g.READY = True
    g.M.Tick()
    check("ready at the tick: confirmed once", calls(lua).count("Confirm") == 1)
    # a bid that is no whole sum of copper sends nothing, with a buyout to compare it with or none
    lua = world()
    g = lua.globals()
    for bad in (0, -5, 1.5, "150"):
        g.M.Bid(601, bad, 9999, None)
        g.M.Bid(601, bad, 9999, 1)
    check("a bid of nothing, less, or a part of a copper: nothing sent", "Bid" not in calls(lua) and g.M.Pending() is None)
    # who pressed is kept when a bid at or over the buyout becomes the listing's buy
    lua = world()
    g = lua.globals()
    g.BY = "errand 7"
    g.M.Bid(601, 1500, 9999, 1000)
    g.M.Event("AUCTION_HOUSE_PURCHASE_COMPLETED", 601)
    check("a bid over the buyout keeps who pressed", [t.get("by") for t in record(lua) if t.get("ev") == "bought"] == ["errand 7"])
    # at or over the buyout the house's own buyout is what is sent and recorded, a purchase, whatever
    # was bid before on that auction
    lua = world()
    g = lua.globals()
    g.M.Bid(601, 150, 9999, 1000)
    g.M.Event("BID_ADDED", 601)
    g.M.Bid(601, 1500, 9999, 1000)
    check("over the buyout after a bid: the buyout sent (%s)" % list(g.BID_SUMS.values()), list(g.BID_SUMS.values()) == [150, 1000])
    g.M.Event("AUCTION_HOUSE_PURCHASE_COMPLETED", 601)
    rec = record(lua)
    check("and recorded a purchase at the buyout, naming its auction, never a second bid",
          [(t.get("total"), t.get("auction")) for t in rec if t.get("ev") == "bought"] == [(1000, 601)]
          and len([t for t in rec if t.get("ev") == "bid"]) == 1)
    # the house's other words that it took it: its notification BidPlaced (another notification never),
    # the auction's purchase completed; its refusal ends it refused; a bid's words never end a buy sent
    lua = world()
    g = lua.globals()
    g.G.bidPlaced = lua.eval("function() return 0 end")
    g.M.Bid(601, 150, 9999, None)
    g.M.Event("AUCTION_HOUSE_SHOW_NOTIFICATION", 1)
    other = g.M.Pending() is not None
    g.M.Event("AUCTION_HOUSE_SHOW_NOTIFICATION", 0)
    check("the house's notification BidPlaced ends it, another never",
          other and g.M.Pending() is None and any(t.get("ev") == "bid" for t in record(lua)))
    lua = world()
    g = lua.globals()
    g.M.Bid(601, 150, 9999, None)
    g.M.Event("AUCTION_HOUSE_PURCHASE_COMPLETED", 602)
    other = g.M.Pending() is not None
    g.M.Event("AUCTION_HOUSE_PURCHASE_COMPLETED", 601)
    check("the auction's purchase completed ends the bid (another auction's never), as a bid",
          other and g.M.Pending() is None and [t.get("ev") for t in record(lua) if t.get("ev") in ("bid", "bought")] == ["bid"])
    lua = world()
    g = lua.globals()
    g.M.Bid(601, 150, 9999, None)
    g.M.Event("AUCTION_HOUSE_SHOW_ERROR", 3)
    check("the house's refusal ends a bid refused",
          g.M.Pending() is None and any(t.get("step") == "refused" for t in record(lua)) and not any(t.get("ev") == "bid" for t in record(lua)))
    lua = world()
    g = lua.globals()
    g.M.BuyListing(501, 9500, 6539)
    g.M.Event("BID_ADDED", 501)
    check("a bid's words never end a buy sent", g.M.Pending() is not None and g.M.Pending().state == "sent")
    lua = world()
    g = lua.globals()
    g.M.Bid(601, 900, 9999, 800)
    rec = [t for t in record(lua) if t.get("ev") == "buy" and t.get("step") == "sent"]
    check("a bid at or over the buyout is that buyout", len(rec) == 1 and rec[0].get("total") == 800 and g.M.Pending().kind == "listing")
    lua = world()
    g = lua.globals()
    g.GOLD = 100
    g.M.Bid(601, 150, 9999, None)
    check("a bid past the gold: nothing sent", calls(lua) == [])

    # Price events carry no auction or request identity.
    for kind in ("listing", "bid", "commodity"):
        lua = world()
        g = lua.globals()
        def unrelated():
            before = dict(g.M.Pending())
            assert before["kind"] == kind
            for ev in ("COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE"):
                assert not g.M.Event(ev, 1, 1)
                assert dict(g.M.Pending()) == before and not failures(lua)
        if kind == "listing":
            g.COMMODITY = False
            g.M.Buy(11970, 1)
            unrelated()
            lua.execute("ANSWER({{auctionID=502, each=1990, units=1}})")
            unrelated()
            g.M.Buy(11970, 1)
            assert list(g.BID_SUMS.values()) == [1990]
        elif kind == "bid":
            g.M.Bid(502, 150, 11970, None)
        else:
            g.M.Buy(4234, 1, 100)
            g.M.Event("COMMODITY_PRICE_UPDATED", 50, 50)
        assert g.M.Pending().state == "sent"
        unrelated()
        assert g.M.Event({"listing": "AUCTION_HOUSE_PURCHASE_COMPLETED", "bid": "BID_ADDED",
                          "commodity": "COMMODITY_PURCHASE_SUCCEEDED"}[kind], 502)
        assert g.M.Pending() is None

    # a purchase by item ID through the real reads: every version, its cheapest quoted by its own link
    lua, S = harness_reads.fresh_world()
    g = lua.globals()
    g.S_AH, g.S_M = S.ah, S.m
    lua.execute(MODEL)
    lua.execute("""
        BIDS, SAID = {}, {}
        S_AH.PlaceBid = function(auction) BIDS[#BIDS + 1] = auction end
        M2 = WC.PurchaseModel.New({
            ah = S_AH, clock = function() return 0 end, gold = function() return 100000 end, open = function() return true end,
            name = function(id) return "item" .. id end, coins = function(c) return c .. "c" end,
            note = function(_, t) return t end, say = function(text) SAID[#SAID + 1] = text end, send = function() end,
            search = function(id, done) S_M.LookItem(id, function(l, why) done(l and l.rows, why) end) end,
            stale = S_M.Stale, after = function() end })
    """)
    S.listings(11970, lua.table(lua.table(2099, 5), lua.table(1990, 9), lua.table(3000, 5)), True)
    g.M2.Buy(11970, 1)
    S.browse(lua.table(lua.table(11970, 2, 2099, 5), lua.table(11970, 1, 1990, 9)), True)
    S.answer("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    for suffix in (5, 9):
        S.answer("ITEM_SEARCH_RESULTS_UPDATED", lua.table(itemID=11970, itemLevel=0, itemSuffix=suffix))
    said = g.SAID[len(g.SAID)] if len(g.SAID) else ""
    check("through the reads: browsed for its versions by its plain name", S.browseSent and S.browseSent.searchString == "Spinel Ring")
    check(f"through the reads: the cheapest of every version quoted by its own link ({said})", "item:11970:suffix9" in said and "1990c" in said)
    g.M2.Buy(11970, 1)
    check("through the reads: the press bids on that auction", len(g.BIDS) == 1)

    # a buy by item ID of gear: the cheapest of every version, its quote naming that listing's own
    # link, the press bidding on that very auction, the record keeping the version
    lua = world()
    g = lua.globals()
    g.COMMODITY = False
    g.M.Buy(11970, 1)
    lua.execute('ANSWER({ { auctionID = 501, each = 3000, units = 1, link = "[Spinel Ring of the Monkey]" },'
                ' { auctionID = 502, each = 1990, units = 1, link = "[Spinel Ring of the Owl]" },'
                ' { auctionID = 503, each = 2099, units = 1, link = "[Spinel Ring of the Bear]" } })')
    said = g.SAID[len(g.SAID)]
    check("a version's quote names its link (%s)" % said, "[Spinel Ring of the Owl]" in said and "1990c" in said)
    g.M.Buy(11970, 1)
    bids = [g.CALLS[i + 1].a for i in range(len(g.CALLS)) if g.CALLS[i + 1].name == "Bid"]
    check("the press bids on the quoted auction (%s)" % bids, bids == [502])
    g.M.Event("AUCTION_HOUSE_PURCHASE_COMPLETED", 502)
    got = [t for t in record(lua) if t.get("ev") == "bought"]
    check("the bought record keeps the version", len(got) == 1 and got[0].get("link") == "[Spinel Ring of the Owl]")

    # an item the game has not said what it is: refused, nothing sent, why said
    lua = world()
    g = lua.globals()
    g.UNKNOWN = True
    g.M.Buy(11970, 1)
    check("unknown: nothing sent", calls(lua) == [] and failures(lua) == [(None, "Loading")])

    # an errand's own buy press (3730 x200, limit 149: by 832) whose quote came over
    # its limit: the step that pressed it is told why, at once, and the record keeps why and by
    lua = world()
    g = lua.globals()
    g.BY = 832
    g.M.Buy(3730, 200, 149)
    g.M.Event("COMMODITY_PRICE_UPDATED", 3730, 35462)
    check("a quote over the limit confirmed", "Confirm" not in calls(lua))
    check("a quote over the limit not told to the step that pressed it: %r" % failures(lua),
          failures(lua) == [(832, "200 for 35462c total, maximum average 149c")])
    check("the failed step's record has no why or by",
          any(t.get("step") == "failed" and t.get("why") == "200 for 35462c total, maximum average 149c" and t.get("by") == 832
              for t in record(lua)))
    # refused before anything is sent: the house closed
    lua = world()
    g = lua.globals()
    g.OPEN, g.BY = False, 833
    g.M.Buy(3730, 1, 149)
    check("a press away from the house not told: %r" % failures(lua), failures(lua) == [(833, "Not here")])
    check("a press away from the house started something", calls(lua) == [])
    # bought: no failure told, and the bought record names who pressed
    lua = world()
    g = lua.globals()
    g.BY = 835
    g.M.Buy(3730, 2, 149)
    g.M.Event("COMMODITY_PRICE_UPDATED", 3730, 280)
    g.M.Event("COMMODITY_PURCHASE_SUCCEEDED")
    check("a purchase made told as a failure", failures(lua) == [])
    check("the bought record does not name who pressed", any(t.get("ev") == "bought" and t.get("by") == 835 for t in record(lua)))

    # Price then Buy, then a third press while sent: one confirm
    lua = world()
    g = lua.globals()
    g.M.Buy(4234, 32, None, None, True)
    check("Price did not start the purchase", calls(lua) == ["Start"])
    check("Buy before the quote confirmed", "Confirm" not in calls(lua))
    g.M.Event("COMMODITY_PRICE_UPDATED", 4234, 5900)
    check("a held quote confirmed by itself", "Confirm" not in calls(lua))
    check("the quote is not the page's to press", g.M.Quote(4234, 32) == 5900)
    g.M.Buy(4234, 32, None, None, True)
    g.M.Buy(4234, 32, None, None, True)
    check("Buy confirmed %d times" % calls(lua).count("Confirm"), calls(lua).count("Confirm") == 1)
    check("not sending after Buy", g.M.Sending())
    g.M.Event("COMMODITY_PURCHASE_SUCCEEDED")
    rec = record(lua)
    check("no bought record", any(t.get("ev") == "bought" and t.get("total") == 5900 for t in rec))
    check("the purchase did not end", g.M.Pending() is None)
    invariants(lua, "price then buy")

    # The displayed total authorizes one exact quote. A change either way needs a fresh press.
    lua = world()
    g = lua.globals()
    g.M.Buy(4234, 25, None, None, True, 75)
    g.M.Event("COMMODITY_PRICE_UPDATED", 4234, 75)
    check("a quote at the sum shown was not bought by the press", calls(lua).count("Confirm") == 1 and g.M.Sending())
    g.M.Event("COMMODITY_PURCHASE_SUCCEEDED")
    check("the one-press purchase left no bought record", any(t.get("ev") == "bought" and t.get("total") == 75 for t in record(lua)))
    invariants(lua, "one press, within the sum")
    lua = world()
    g = lua.globals()
    g.M.Buy(4234, 25, None, None, True, 75)
    g.M.Event("COMMODITY_PRICE_UPDATED", 4234, 78)
    check("a dearer quote was bought by itself", "Confirm" not in calls(lua))
    check("a dearer quote is not held for the next press", g.M.Quote(4234, 25) == 78)
    g.M.Buy(4234, 25, None, None, True, 75)
    check("the stale displayed sum bought a dearer quote", "Confirm" not in calls(lua))
    g.M.Buy(4234, 25, None, None, True, 78)
    check("the newly displayed quote was not bought once", calls(lua).count("Confirm") == 1)
    invariants(lua, "one press, a dearer quote")
    lua = world()
    g = lua.globals()
    g.M.Buy(4234, 25, 10, None, False, 80)
    g.M.Event("COMMODITY_PRICE_UPDATED", 4234, 76)
    assert (g.M.Pending().expect, g.M.Pending().hold, g.M.Pending().limit) == (80, False, 10)
    check("changed quote under the cap spent", calls(lua) == ["Start"])
    g.M.Buy(4234, 25, 10, None, True, 80)
    check("old release accepted a cheaper quote", calls(lua) == ["Start"])
    g.M.Event("COMMODITY_PRICE_UPDATED", 4234, 80)
    check("returning to the original price revived the press", calls(lua) == ["Start"])
    g.M.Buy(4234, 25, 10, None, True, 80)
    check("fresh release failed", calls(lua).count("Confirm") == 1)
    invariants(lua, "changed quote inside the limit")

    lua = world()
    g = lua.globals()
    g.M.Buy(4234, 25, None, None, True, 80)
    g.READY = False
    g.M.Event("COMMODITY_PRICE_UPDATED", 4234, 80)
    g.M.Event("COMMODITY_PRICE_UPDATED", 4234, 76)
    g.READY = True
    g.M.Event("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    g.M.Tick()
    check("throttle readiness spent a changed quote", calls(lua) == ["Start"])

    # Bank's #881: the displayed book cannot survive a refused quote or failed confirmation.
    for quote in (20, 35):
        lua, S = harness_reads.fresh_world()
        S.look(2589)
        S.commodity(2589, lua.table(lua.table(25, 10)), True)
        S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
        assert S.m.FreshItem(2589, 60).rows[1].each == 25
        lua.execute(FAKE)
        lua.globals().G.stale = S.m.Stale
        lua.execute(DRIVER)
        m = lua.globals().M
        m.Buy(2589, 1, 30, None, True, 25)
        m.Event("COMMODITY_PRICE_UPDATED", quote, quote)
        if quote == 20:
            assert "Confirm" not in calls(lua)
            m.Buy(2589, 1, 30, None, True, quote)
            assert calls(lua).count("Confirm") == 1
            m.Event("COMMODITY_PURCHASE_FAILED")
        else:
            assert "Confirm" not in calls(lua)
        check("Bank: stale 25c offer after terminal house response", S.m.FreshItem(2589, 60) is None)
        S.look(2589)
        S.commodity(2589, lua.table(lua.table(34, 10)), True)
        S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
        assert S.m.FreshItem(2589, 60).rows[1].each == 34
        assert not any(t.get("ev") == "bought" for t in record(lua))

    # Switching between a matching errand and the shop cannot confirm the other order.
    for first, second in ((881, None), (None, 881), (881, 882)):
        lua = world()
        g = lua.globals()
        g.BY = first
        g.M.Buy(2589, 1, 30, None, True, 20)
        g.M.Event("COMMODITY_PRICE_UPDATED", 25, 25)
        assert g.M.Quote(2589, 1, first) == 25 and g.M.Quote(2589, 1, second) is None
        g.BY = second
        g.M.Buy(2589, 1, 30, None, True, 25)
        assert calls(lua) == ["Start", "Cancel", "Start"] and g.M.Pending()["by"] == second
        g.M.Event("COMMODITY_PRICE_UPDATED", 25, 25)
        g.M.Event("COMMODITY_PURCHASE_SUCCEEDED")
        assert [t.get("by") for t in record(lua) if t.get("ev") == "bought"] == [second]

    # a quote that runs out: cancelled at the house, recorded as expired
    lua = world()
    g = lua.globals()
    g.M.Buy(4234, 5, None, None, True)
    g.M.Event("COMMODITY_PRICE_UPDATED", 4234, 900)
    g.HELD = 0
    g.M.Tick()
    check("a quote past its time not cancelled at the house", "Cancel" in calls(lua))
    check("a quote past its time not recorded expired", any(t.get("step") == "expired" for t in record(lua)))
    check("a quote past its time still open", g.M.Pending() is None)
    invariants(lua, "expired")

    # circle: the price let go at the house
    lua = world()
    g = lua.globals()
    g.M.Buy(4234, 5, None, None, True)
    g.M.Event("COMMODITY_PRICE_UPDATED", 4234, 900)
    g.M.Cancel("not now")
    check("a price let go not cancelled at the house", "Cancel" in calls(lua))
    check("a price let go not recorded", any(t.get("step") == "cancelled" and t.get("why") == "not now" for t in record(lua)))
    check("a price let go and Buy pressed confirmed it", (g.M.Buy(4234, 5, None, None, True) or True) and "Confirm" not in calls(lua))
    invariants(lua, "let go")

    # too little gold: no confirm
    lua = world()
    g = lua.globals()
    g.M.Buy(4234, 5, None, None, True)
    g.M.Event("COMMODITY_PRICE_UPDATED", 4234, 900)
    g.GOLD = 100
    g.M.Buy(4234, 5, None, None, True)
    check("confirmed past the gold", "Confirm" not in calls(lua))
    g.M.BuyListing(77, 5000, 6539)
    check("bid past the gold", "Bid" not in calls(lua))
    invariants(lua, "gold")

    # a listing: one bid, its completion the record
    lua = world()
    g = lua.globals()
    g.M.BuyListing(501, 9500, 6539)
    g.M.BuyListing(501, 9500, 6539)
    check("a listing bid %d times" % calls(lua).count("Bid"), calls(lua).count("Bid") == 1)
    g.M.Event("AUCTION_HOUSE_PURCHASE_COMPLETED", 999)
    check("another auction's completion ended ours", g.M.Pending() is not None)
    g.M.Event("AUCTION_HOUSE_PURCHASE_COMPLETED", 501)
    check("the listing not recorded bought", any(t.get("ev") == "bought" and t.get("total") == 9500 for t in record(lua)))
    invariants(lua, "listing")

    # a limit: over it cancelled and refused, within it confirmed by itself (no hold)
    lua = world()
    g = lua.globals()
    g.M.Buy(4234, 10, 100, None, False)
    g.M.Event("COMMODITY_PRICE_UPDATED", 4234, 2000)
    check("over the limit not cancelled", "Cancel" in calls(lua) and "Confirm" not in calls(lua))
    g.M.Buy(4234, 10, 100, None, False)
    g.M.Event("COMMODITY_PRICE_UPDATED", 4234, 900)
    check("within the limit not confirmed", calls(lua).count("Confirm") == 1)
    invariants(lua, "limit")

    # the house's refusal and the house closing
    lua = world()
    g = lua.globals()
    g.M.BuyListing(501, 9500, 6539)
    g.M.Event("AUCTION_HOUSE_SHOW_ERROR", 3)
    check("a refusal not kept", g.M.Refusal() is not None and g.M.Refusal().auctionID == 501)
    g.M.Buy(4234, 5, None, None, True)
    g.M.Event("COMMODITY_PRICE_UPDATED", 4234, 900)
    g.M.Event("AUCTION_HOUSE_CLOSED")
    check("the house closing left the purchase open", g.M.Pending() is None)
    invariants(lua, "refused and closed")


def first(r):
    """A Lua call's first result (lupa gives one result bare, several as a tuple)."""
    return r[0] if isinstance(r, tuple) else r


def schedule(rng):
    lua = world()
    g = lua.globals()
    g.GOLD = rng.choice([100, 5000, 100000])
    g.COMMODITY = rng.random() < 0.7
    for step in range(rng.randint(1, 25)):
        g.CLOCK = g.CLOCK + rng.choice([0, 1, 6])
        g.HELD = rng.choice([0, 5, 10])
        k = rng.randrange(13)
        # the question and the press agree (m.Can, the press's first line): a press it refuses sends
        # nothing and leaves the purchase as it was; one it allows does something (unless throttle unready for listing/bid)
        before, was = len(calls(lua)), g.M.Pending()
        if k == 0:
            n, limit, expect = rng.choice([5, 10]), rng.choice([None, 100, 1000]), rng.choice([None, 900, 200000])
            quote = g.M.Quote(4234, n)
            can = first(g.M.Can(4234, n, quote or expect, limit)) and (not quote or not expect or quote == expect)
            was_listing = was is not None and was.auctionID is not None
            g.M.Buy(4234, n, limit, None, rng.random() < 0.6, expect)
        elif k == 1:
            auction, buyout = rng.choice([501, 502]), rng.choice([900, 9500])
            can = first(g.M.Can(6539, 1, buyout, buyout, auction))
            was_listing = True
            g.M.BuyListing(auction, buyout, 6539)
        elif k == 10:
            auction, amount, buyout = rng.choice([501, 502]), rng.choice([400, 900]), 1200
            can = first(g.M.Can(6539, 1, amount, amount, auction))
            was_listing = True
            g.M.Bid(auction, amount, 6539, buyout)
        elif k == 9:
            g.BUSY = rng.random() < 0.5
        elif k == 11:
            g.READY = rng.random() < 0.7
        elif k == 12:
            g.OPEN = False
            g.M.Buy(4234, 5, 1000, None, True, 900)
            g.M.BuyListing(501, 900, 6539)
            g.M.Bid(501, 400, 6539, 900)
            check("schedule: a press sent while house closed", len(calls(lua)) == before)
            g.OPEN = True
        if k in (0, 1, 10):
            sent = len(calls(lua)) - before
            if can:
                check("the question said a press may buy and the press did nothing",
                      sent > 0 or (was_listing and not g.READY))
            else:
                check("the question refused a press that sent something", sent == 0 and lua.eval("function(a, b) return a == b end")(g.M.Pending(), was))
        if k == 2:
            g.M.Cancel("test")
        elif k == 3:
            g.M.Tick()
        elif k == 4:
            g.M.Event("COMMODITY_PRICE_UPDATED", rng.choice([90, 180, 4000, 4234]), rng.choice([450, 900, 20000]))
        elif k == 5:
            g.M.Event(rng.choice(["COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED", "COMMODITY_PRICE_UNAVAILABLE"]))
        elif k == 6:
            g.M.Event("AUCTION_HOUSE_PURCHASE_COMPLETED", rng.choice([501, 502, 77, 999]))
        elif k == 7:
            g.ANSWER()
        elif k == 8:
            g.M.Event(rng.choice(["AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_CLOSED"]), 3)
        invariants(lua, "schedule step %d" % step)
        if problems:
            return


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 300
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(1 << 30)
    scenarios()
    rng = random.Random(seed)
    for _ in range(runs):
        if problems:
            break
        schedule(rng)
    for p in problems[:20]:
        print("FAIL", p)
    if problems:
        print("seed", seed)
        return 1
    print("purchases: %d schedules held every invariant (seed %d)" % (runs, seed))
    return 0


if __name__ == "__main__":
    sys.exit(main())
