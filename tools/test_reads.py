"""Tests for our reads of the auction house (addon/WowCompanion_Market/ReadModel.lua) against a
scripted fake C_AuctionHouse whose message throttle holds after every query until the house
answers, as the game's does.

    python -I tools/guard.py tools/test_reads.py [runs] [seed]      (needs lupa)

Runs on the game's Lua 5.1 (tools/luagame.py). Scenarios first (looks in a row, a deep ladder's
batches, a browse behind a look, a silent house, a throttle never ready, the house closing, what the
reads hold read back), then random schedules of looks, reads, browses, answers, throttle states,
closings and time. After each step these must hold:
  1. nothing of ours is sent while the throttle is not ready (a query of ours the house left
     unanswered held it, every press at the house refused, until the game was quit, 2026-12-05):
     so never two of ours outstanding, and never one into a throttle that waits
  2. nothing is sent with the house closed
  3. every look asked ends exactly once (answered, or why not), and none is left when the house closes
  4. a look waits at most WAIT + ANSWER seconds of a house that takes nothing of ours
"""
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

from wowsim.market import FAKE, MODEL, ROOT, fresh_world  # noqa: E402,F401

failures = []


def check(what, ok):
    if not ok:
        failures.append(what)
    return ok


def calls(S, since=0):
    return [S.calls[i + 1].name for i in range(since, len(S.calls))]


def violations(S):
    return [S.violations[i + 1] for i in range(len(S.violations))]


def bid_scenarios():
    """The player's bids: one query through the same pump, behind a look out, never into a busy
    throttle; the list kept as read, each row the player's or another's; unanswered, or the house
    closed, its asker is told why and nothing is kept."""
    # a look by ID alone: nothing asked before the game holds the item's data (its key is level 0 until
    # then, which the house does not answer), then asked by the game's key and kept as the item's ID
    lua, S = fresh_world()
    g = lua.globals()
    g.LEVELS[12223] = 5
    g.HELD_DATA[12223] = False
    got = []
    S.read(lua.table(12223), lambda text: got.append(text))
    check("a look by ID: nothing asked before the item's data", calls(S) == [] and got == [])
    g.S_release(12223)
    check("a look by ID: asked by the game's key once loaded", calls(S) == ["SendSearchQuery"] and g.ASKED_LEVEL == 5)
    S.commodity(12223, lua.table(lua.table(161, 2)), True)
    S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 12223)
    check("a look by ID: answered and kept as its ID: %r" % got,
          len(got) == 1 and "did not answer" not in got[0] and "never read" not in got[0] and S.store("Horde")[12223] is not None)
    # one commodity, one look: Sell's look by a bag item's key (the item's own level in it) and a look by
    # its ID are kept as one, so what the reads hold is the newest alone (2026-12-09: Live merged a post's
    # look of hours before with the fresh one, "single listings", its total doubled)
    lua, S = fresh_world()
    S.commodity(12223, lua.table(lua.table(150, 4343)), True)
    S.m.Look(12223, lambda *_: None, lua.table(itemID=12223, itemLevel=5, itemSuffix=0))
    S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 12223)
    S.tick(3 * 3600)
    S.commodity(12223, lua.table(lua.table(161, 6389)), True)
    S.read(lua.table(12223), lambda text: None)
    S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 12223)
    live = S.m.Live(12223)[0]
    text = S.m.LiveText(12223)
    check(f"a commodity's looks by a bag item's key and by its ID are one ({list(S.store('Horde').keys())})",
          list(S.store("Horde").keys()) == [12223])
    check(f"what the reads hold of a commodity is its newest look alone ({text})",
          live.total == 6389 and live.commodity and "by quantity" in text and "read 0 s ago" in text and "150c" not in text)
    lua, S = fresh_world()
    a = S.look(2672)
    S.bids(lua.table(501, 502))
    S.bids(lua.table(501, 502, 503))
    check("bids: wait behind the look out", calls(S) == ["SendSearchQuery"])
    # the player's own auctions are asked through the same pump: in their turn, never into a busy house
    S.owned()
    check("owned: waits behind the look out", calls(S) == ["SendSearchQuery"])
    S.commodity(2672, lua.table(lua.table(69, 40)), True)
    S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 2672)
    check("owned: sent after the look's answer, alone", calls(S) == ["SendSearchQuery", "QueryOwnedAuctions"])
    S.answer("OWNED_AUCTIONS_UPDATED")
    check("owned: answered, the bids go out", calls(S) == ["SendSearchQuery", "QueryOwnedAuctions", "QueryBids"] and not violations(S))
    lua, S = fresh_world()
    S.m.Owned()
    S.m.Owned()
    check("owned: duplicate request while in flight is coalesced", calls(S) == ["QueryOwnedAuctions"])
    S.set("ready", True)
    S.tick(lua.globals().WC.ReadModel.ANSWER + 0.1)
    S.set("ready", True)
    S.m.Owned()
    check("owned: a timeout cannot release the send", calls(S) == ["QueryOwnedAuctions"])
    S.event("AUCTION_HOUSE_SHOW_ERROR")
    assert calls(S) == ["QueryOwnedAuctions"] * 2
    S.bids(lua.table())
    S.set("ready", True)
    S.m.Event("OWNED_AUCTIONS_UPDATED")
    check("owned: reply releases the waiting bids without FIFO serial assumptions",
          calls(S)[-1] == "QueryBids" and not violations(S))
    lua, S = fresh_world()
    a = S.look(2672)
    S.bids(lua.table(501, 502))
    S.bids(lua.table(501, 502, 503))
    S.commodity(2672, lua.table(lua.table(69, 40)), True)
    S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 2672)
    check("bids: one query, after the look's answer", calls(S) == ["SendSearchQuery", "QueryBids"])
    check("bids: the auction IDs last asked go with it", list(S.bidIDs.values()) == [501, 502, 503])
    S.bidList(lua.table(lua.table(501, 9999, 120, "Player-1"), lua.table(502, 9998, 300, "Player-7")))
    S.answer("BIDS_UPDATED")
    read = S.bidsRead()
    rows = [(read.rows[i + 1].auctionID, read.rows[i + 1].id, read.rows[i + 1].bid, read.rows[i + 1].mine) for i in range(len(read.rows))]
    check(f"bids: the list kept, each row the player's or another's ({rows})", rows == [(501, 9999, 120, True), (502, 9998, 300, False)])
    check("bids: both askers told once it is in", list(S.bidsEnded.values()) == ["in", "in"])
    check("bids: the list says it is whole", read.full is True)
    check("bids: the bus says so", "AH_BIDS" in list(S.sent.values()))
    check("bids: nothing left out, nothing sent into a busy throttle", S.out() is None and not violations(S))
    S.bids(lua.table())
    pending = S.bidsRead()
    assert read.full and not pending.full and lua.globals().rawequal(pending.rows, read.rows)
    assert lua.globals().rawequal(pending, S.bidsRead())
    S.bids(lua.table(501))
    S.bidList(lua.table())
    S.answer("BIDS_UPDATED")
    assert S.publishedFull is False and not S.bidsRead().full
    assert len(S.bidsRead().rows) == 0 and len(pending.rows) == 2
    S.answer("BIDS_UPDATED")
    assert S.publishedFull is True and S.bidsRead().full and len(S.bidsRead().rows) == 0
    # the house's own update of the list, unasked: kept as read, no query of ours
    S.bidList(lua.table(lua.table(501, 9999, 150, "Player-7")))
    S.event("BIDS_UPDATED")
    check("bids: an update unasked is kept", S.bidsRead().rows[1].mine is False and calls(S).count("QueryBids") == 3)
    # unanswered: its asker told, the last list stands; then the house closing ends one waiting
    S.bids(lua.table(501))
    S.tick(6)
    check("bids: unanswered in time, its asker told why", "did not answer" in list(S.bidsEnded.values())[-1])
    check("bids: the list last read stands", S.bidsRead().rows[1].bid == 150)
    S.bids(lua.table(501))
    S.event("AUCTION_HOUSE_CLOSED")
    S.set("house", None)
    check("bids: the house closing ends the one waiting", "closed" in list(S.bidsEnded.values())[-1])
    S.bids(lua.table(501))
    check("bids: asked with the house closed, told so, nothing sent", "closed" in list(S.bidsEnded.values())[-1] and not violations(S))
    check("bids: away, the list as last read at the player's house", S.bidsRead().rows[1].auctionID == 501)

    for end in ("error", "deadline", "unsent"):
        lua, S = fresh_world()
        S.bids(lua.table())
        S.bids(lua.table(501))
        S.bidList(lua.table())
        if end == "unsent":
            S.event("BIDS_UPDATED")  # throttle still closed
        else:
            S.answer("BIDS_UPDATED")
        assert S.publishedFull is False and not S.bidsRead().full
        if end == "deadline":
            S.tick(lua.globals().WC.ReadModel.ANSWER)
            assert S.out() is not None
        elif end == "unsent":
            S.tick(lua.globals().WC.ReadModel.WAIT)
            assert S.out() is None
        else:
            S.answer("AUCTION_HOUSE_SHOW_ERROR")
            assert S.out() is None
        assert S.publishedFull is True and S.bidsRead().full and len(S.bidsRead().rows) == 0, end
        assert list(S.sent.values()) == ["AH_BIDS", "AH_BIDS"]
        assert len(S.bidsEnded) == 2
        if end == "deadline":
            S.answer("AUCTION_HOUSE_SHOW_ERROR")
            assert S.out() is None and len(S.bidsEnded) == 2 and len(S.sent) == 2

    lua, S = fresh_world()
    S.event("BIDS_UPDATED")
    S.bids(lua.table())
    S.bids(lua.table())
    S.answer("AUCTION_HOUSE_SHOW_ERROR")
    assert not S.bidsRead().full and len(S.sent) == 1
    S.answer("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
    assert S.publishedFull is True and len(S.sent) == 2


def broken_replies():
    for reader, event in (("GetCommoditySearchResultInfo", "COMMODITY_SEARCH_RESULTS_UPDATED"),
                          ("GetItemSearchResultInfo", "ITEM_SEARCH_RESULTS_UPDATED")):
        lua, S = fresh_world()
        if reader.startswith("GetCommodity"):
            S.commodity(20, lua.table(lua.table(150, 2)), True)
            key = 20
        else:
            S.listings(20, lua.table(lua.table(150)), True)
            key = lua.table(itemID=20)
        first, joined, next_item = S.look(20), S.look(20), S.look(21)
        original = S.ah[reader]
        S.ah[reader] = lua.eval('function() error("unreadable row") end')
        S.answer(event, key)
        assert not S.m.Looking(20) and S.m.Fresh(20) is None and S.m.Listed(1) is None
        assert S.lastQuery() == ("SendSearchQuery", 21)
        for n in (first, joined):
            assert S.ended[n].times == 1 and "unreadable row" in S.ended[n].text and not S.ended[n].look
        retry = S.look(20)
        S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 21)
        assert S.ended[next_item].times == 1 and S.lastQuery() == ("SendSearchQuery", 20)
        S.ah[reader] = original
        S.answer(event, key)
        S.tick(100)
        assert S.m.Fresh(20, 100).full and S.ended[retry].look.rows[1].each == 150
        assert not S.m.Looking() and S.out() is None and all(e.times == 1 for e in S.ended.values())

    lua, S = fresh_world()
    answers = []
    S.read(lua.table(11970), answers.append)
    S.read(lua.table(11970), answers.append)
    S.bids(lua.table())
    S.ah.GetBrowseResults = lua.eval('function() error("broken browse") end')
    S.answer("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert not S.m.LookingItem(11970) and len(answers) == 2 and all("broken browse" in a for a in answers)
    assert S.lastQuery()[0] == "QueryBids"
    S.answer("BIDS_UPDATED")
    S.bids(lua.table())
    S.look(21)
    S.ah.GetNumBids = lua.eval('function() error("broken bids") end')
    S.answer("BIDS_UPDATED")
    assert S.publishedFull and S.bidsRead().full and S.lastQuery() == ("SendSearchQuery", 21)
    S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 21)
    S.tick(100)
    assert len(S.bidsEnded) == 2 and "broken bids" in S.bidsEnded[2] and len(answers) == 2


def scenarios():
    bid_scenarios()
    broken_replies()
    lua, S = fresh_world()
    S.look(2589)
    S.commodity(2589, lua.table(lua.table(15, 5, 5), lua.table(20, 100, 1), lua.table(22, 4)), True)
    S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
    rows = S.m.FreshItem(2589, 60).rows
    order = lua.globals().WC.ReadModel.CommodityOrder
    assert order(rows, 100, 20)[:2] == (99, 1980)
    assert order(rows, 100, None)[:2] == (103, 2002)
    mixed = lua.table(lua.table(units=2, each=8), lua.table(units=4, each=12))
    assert order(mixed, 5, 10) == (4, 40, 2)
    assert order(mixed, 1, 10) == (4, 8, 1)
    assert sum(rows[i].units for i in range(1, len(rows) + 1) if rows[i].mine) == 6
    for old_answer in ("late", "timeout"):
        lua, S = fresh_world()
        first = S.look(2589)
        S.m.Stale(2589)
        second = S.look(2589)
        S.commodity(2589, lua.table(lua.table(25, 10)), True)
        if old_answer == "late":
            S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
            assert S.m.FreshItem(2589, 60) is None
            assert calls(S).count("SendSearchQuery") == 2
            S.commodity(2589, lua.table(lua.table(34, 10)), True)
            S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
            assert S.m.FreshItem(2589, 60).rows[1].each == 34
            assert S.ended[first].times == S.ended[second].times == 1
        else:
            S.tick(lua.globals().WC.ReadModel.ANSWER + 0.1)
            assert calls(S).count("SendSearchQuery") == 1  # timeout does not release the house's throttle
            assert S.ended[first].times == S.ended[second].times == 1
            S.set("ready", True)
            S.event("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
            # Ambiguous late answer for the timed-out query is drained, not accepted as current.
            S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
            assert S.m.FreshItem(2589, 60) is None
            third = S.look(2589)
            assert calls(S).count("SendSearchQuery") == 2
            S.commodity(2589, lua.table(lua.table(34, 10)), True)
            S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
            assert S.m.FreshItem(2589, 60).rows[1].each == 34
            assert S.ended[third].times == 1
    lua, S = fresh_world()
    R = lua.globals().WC.ReadModel

    # three looks asked at once go out one at a time, each when the one before was answered
    a, b, c = S.look(2672), S.look(2318), S.look(4306)
    check("in a row: one query out", calls(S) == ["SendSearchQuery"])
    S.commodity(2672, lua.table(lua.table(69, 40), lua.table(80, 5)), True)
    S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 2672)
    check("in a row: the first ended with its rows", S.ended[a].times == 1 and "69c x40" in S.ended[a].text)
    check("in a row: the second sent after", calls(S) == ["SendSearchQuery"] * 2 and S.lastQuery()[1] == 2318)
    S.commodity(2318, lua.table(), True)
    S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 2318)
    S.listings(4306, lua.table(lua.table(500), lua.table(300), lua.table(0, None, 120, 100), lua.table(0, None, 80)), True)
    S.answer("ITEM_SEARCH_RESULTS_UPDATED", lua.table(itemID=4306))
    check("in a row: all three ended once", all(S.ended[n].times == 1 for n in (a, b, c)))
    check("in a row: a single listing's rows cheapest first", "300c x1, 500c x1" in S.ended[c].text)
    # an auction with no buyout: kept apart, a bid only, least next bid first
    lk = S.ended[c].look
    bids = [(lk.bids[i + 1].minBid, lk.bids[i + 1].bid) for i in range(len(lk.bids))] if lk and lk.bids else []
    check(f"bid only: read apart ({bids})", bids == [(80, None), (120, 100)] and len(lk.rows) == 2)
    check("bid only: said in the look's text", "bid only, least next bid first: next bid 80c x1, next bid 120c x1 (high bid 100c)" in S.ended[c].text)
    check("in a row: nothing sent into a busy throttle", not violations(S))

    # what the reads hold, asked nothing: the look with its age; an item never read says so
    S.tick(90)
    text = S.m.LiveText(2672)
    check(f"live: the held look with its age ({text})", "69c x40" in text and "read 90 s ago" in text)
    check("live: never read", "never read" in S.m.LiveText(9999))
    check("live: another house's reads are its own", "never read" in S.m.LiveText(2672, "Neutral"))
    before = len(S.calls)
    S.m.LiveText(2672)
    check("live: reading asks the house nothing", len(S.calls) == before)

    # one look path, the buy search of an item key: the bare key's the rows with no suffix; a version's
    # exact key (a bag item's) its own, kept as its own; never the sell search, which Forever never answers
    lua, S = fresh_world()
    S.listings(11970, lua.table(lua.table(2099, 5), lua.table(1990, 9), lua.table(3000, 5), lua.table(1500)), True)
    n = S.look(11970, 5)
    S.answer("ITEM_SEARCH_RESULTS_UPDATED", lua.table(itemID=11970, itemLevel=0, itemSuffix=5))
    got = S.ended[n].look
    each = sorted(got.rows[i + 1].each for i in range(len(got.rows))) if got else []
    check(f"a version's look: its own listings, by its exact key ({each})", each == [2099, 3000] and calls(S) == ["SendSearchQuery"]
          and S.m.Fresh("11970:5") is not None and S.m.Fresh(11970) is None)
    b = S.look(11970)
    S.answer("ITEM_SEARCH_RESULTS_UPDATED", lua.table(itemID=11970))
    got = S.ended[b].look
    each = sorted(got.rows[i + 1].each for i in range(len(got.rows))) if got else []
    check(f"the bare key's look: the listings with no suffix, kept as the item's ({each})", each == [1500]
          and S.m.Fresh(11970) is not None and "SendSellSearchQuery" not in calls(S))

    # an item's look, every version's (Blizzard's buy flow): equipment not browsed yet browsed for by its
    # name, then each version's key as the browse listed it looked at, the looks read together
    lua, S = fresh_world()
    S.listings(11970, lua.table(lua.table(2099, 5), lua.table(1990, 9), lua.table(3000, 5), lua.table(1500)), True)
    got = []
    S.m.LookItem(11970, lambda l, why, reason: got.append((l, why, reason)))
    check(f"an item's look: browsed for by its plain name first ({calls(S)})", calls(S) == ["SendBrowseQuery"]
          and S.browseSent.searchString == "Spinel Ring")
    S.browse(lua.table(lua.table(11970, 2, 2099, 5), lua.table(11970, 1, 1990, 9), lua.table(11970, 1, 1500)), True)
    S.answer("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    # the first version read in two batches, its siblings waiting: it is read whole (they are its own)
    S.batches(11970, 1)
    key5 = lua.table(itemID=11970, itemLevel=0, itemSuffix=5)
    S.answer("ITEM_SEARCH_RESULTS_UPDATED", key5)
    partial = S.m.FreshItem(11970)
    check("an item's look: the first version's listings shown as it lands", partial is not None and partial.partial is True)
    S.answer("ITEM_SEARCH_RESULTS_ADDED", key5)
    assert S.m.FreshItem(11970).partial
    exact = S.m.Fresh("11970:5")
    assert exact.full and not exact.partial and len(exact.rows) == 2
    for suffix in (9, 0):
        key = lua.table(itemID=11970, itemLevel=0, itemSuffix=suffix)
        S.answer("ITEM_SEARCH_RESULTS_UPDATED", key)
    sent = [S.calls[i + 1].name for i in range(len(S.calls))]
    l = got[0][0] if got else None
    each = sorted(l.rows[i + 1].each for i in range(len(l.rows))) if l else []
    check(f"an item's look: a look a version, each read whole, read together ({sent}, {each})", sent.count("SendSearchQuery") == 3
          and sent.count("RequestMoreItemSearchResults") == 1 and each == [1500, 1990, 2099, 3000] and l.full is True)
    # Another version listed since the last selection; none of the old keys are current.
    S.m.LookItem(11970, lambda l, why, reason: got.append((l, why, reason)))
    assert S.m.FreshItem(11970) is None and calls(S)[-1] == "SendBrowseQuery"
    S.browse(lua.table(lua.table(11970, 1, 840, 8)), True)
    S.answer("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    S.listings(11970, lua.table(lua.table(840, 8)), True)
    S.answer("ITEM_SEARCH_RESULTS_UPDATED", lua.table(itemID=11970, itemSuffix=8))
    assert len(got) == 2 and got[1][0].full and got[1][0].total == 1 and got[1][0].rows[1].each == 840
    # equipment whose name the game has not sent: no browse of a placeholder, no look of its plain
    # version alone; why said
    lua, S = fresh_world()
    S.m.Event("AUCTION_HOUSE_SHOW")
    got = []
    S.m.LookItem(11971, lambda l, why, reason: got.append((why, reason)))
    check(f"an item's look: an unnamed item's versions not asked ({calls(S)}, {got})", calls(S) == [] and got
          and "name" in str(got[0]) and S.m.FailedItem(11971) is not None)
    # its name browse dropped for a newer browse: why said, never its plain version alone
    lua, S = fresh_world()
    got = []
    S.set("ready", False)
    S.m.LookItem(11970, lambda l, why, reason: got.append((why, reason)))
    S.m.Browse(lua.table(words="linen"))
    check(f"an item's look: a dropped name browse says why ({got})", got and "another browse" in str(got[0])
          and S.m.FailedItem(11970) is not None)

    assert got[0][1] == "failed"
    lua, S = fresh_world()
    got = []
    S.m.LookItem(11970, lambda l, why, reason: got.append(reason))
    S.event("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
    assert got == ["dropped"], "a dropped equipment browse must report its own failure"

    lua, S = fresh_world()
    got = []
    S.m.LookItem(11970, lambda l, why, reason: got.append(reason))
    S.browse(lua.table(lua.table(11970, 1, 2099, 5), lua.table(11970, 1, 1990, 9)), True)
    S.answer("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    S.tick(lua.globals().WC.ReadModel.ANSWER)
    assert got == ["unanswered"]
    assert S.m.FailedItem(11970) is not None
    S.answer("ITEM_SEARCH_RESULTS_UPDATED", lua.table(itemID=11970, itemSuffix=5))
    assert calls(S).count("SendSearchQuery") == 1, "a late answer launched the next version"

    # a deep ladder: the rest asked batch by batch while the throttle allows, past six, until full;
    # each batch the item's look at once, the bus told
    lua, S = fresh_world()
    n = S.look(2672)
    S.commodity(2672, lua.table(lua.table(69, 40)), False)
    for _ in range(10):
        S.answer("COMMODITY_SEARCH_RESULTS_ADDED", 2672)
    told = [S.sent[i + 1] for i in range(len(S.sent))].count("AH_LOOK")
    check(f"ladder: the bus told at each batch ({told} of 10)", told == 10 and S.m.Fresh(2672) is not None)
    more = calls(S).count("RequestMoreCommoditySearchResults")
    check(f"ladder: {more} more batches asked, every one the house had (10)", more == 10 and S.ended[n].times == 0)
    S.commodity(2672, lua.table(lua.table(69, 40)), True)
    S.answer("COMMODITY_SEARCH_RESULTS_ADDED", 2672)
    check("ladder: ended once, full", S.ended[n].times == 1 and S.ended[n].look.full is True)
    check("ladder: nothing into a busy throttle", not violations(S))
    # Repeat search in the same second: no previous batch is part of the new request.
    told0 = [S.sent[i + 1] for i in range(len(S.sent))].count("AH_LOOK")
    S.cached[2672] = True
    n2 = S.look(2672)
    assert S.lastQuery() == ("RefreshCommoditySearchResults", 2672)
    assert S.m.Fresh(2672) is None and S.m.Live(2672)[0].rows[1].each == 69
    S.commodity(2672, lua.table(lua.table(70, 3)), False)
    S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 2672)
    S.answer("COMMODITY_SEARCH_RESULTS_ADDED", 2672)
    told1 = [S.sent[i + 1] for i in range(len(S.sent))].count("AH_LOOK")
    check("again: only new batches can appear during a refresh", S.m.Fresh(2672).rows[1].each == 70 and told1 == told0 + 2
          and S.m.Looking(2672))
    S.commodity(2672, lua.table(lua.table(70, 3)), True)
    S.answer("COMMODITY_SEARCH_RESULTS_ADDED", 2672)
    told2 = [S.sent[i + 1] for i in range(len(S.sent))].count("AH_LOOK")
    check("again: ended, the new look is the item's, one message per batch", S.m.Fresh(2672).rows[1].each == 70 and told2 == told1 + 1
          and S.ended[n2].times == 1 and not S.m.Looking(2672))
    S.event("AUCTION_HOUSE_CLOSED")
    S.event("AUCTION_HOUSE_SHOW")
    assert S.m.FreshItem(2672) is None and S.m.Live(2672)[0].total == 3
    S.cached["11970:5"] = True
    S.look(11970, 5)
    assert S.lastQuery() == ("RefreshItemSearchResults", "11970:5")
    S.listings(11970, lua.table(lua.table(91, 5), lua.table(50, 7)), True)
    S.answer("ITEM_SEARCH_RESULTS_UPDATED", lua.table(itemID=11970, itemSuffix=5))
    assert S.m.Fresh("11970:5").rows[1].each == 91
    S.look(11970, 5)
    S.tick(R.ANSWER + 1)
    assert S.m.Fresh("11970:5") is None and S.m.Failed("11970:5")
    assert not violations(S)
    # A queued RequestMore can find a full book. No second event is required.
    for commodity in (True, False):
        lua, S = fresh_world()
        n = S.look(2672)
        if commodity:
            S.commodity(2672, lua.table(lua.table(69, 1)), False)
            S.event("COMMODITY_SEARCH_RESULTS_UPDATED", 2672)
            S.ah.RequestMoreCommoditySearchResults = lua.eval("function(id) assert(id==2672) return true end")
        else:
            S.listings(2672, lua.table(lua.table(69)), False)
            S.event("ITEM_SEARCH_RESULTS_UPDATED", lua.table(itemID=2672))
            S.ah.RequestMoreItemSearchResults = lua.eval("function(key) assert(key.itemID==2672) return true end")
        S.owned()
        S.set("ready", True)
        S.event("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
        assert S.lastQuery()[0] == "QueryOwnedAuctions"
        S.answer("OWNED_AUCTIONS_UPDATED")
        assert S.ended[n].times == 1 and S.ended[n].look.full and S.out() is None
    # another look asked meanwhile: the deep one ends at the batch it has read, the other goes out
    lua, S = fresh_world()
    n = S.look(2672)
    S.commodity(2672, lua.table(lua.table(69, 40)), False)
    S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 2672)
    o = S.look(2318)
    S.answer("COMMODITY_SEARCH_RESULTS_ADDED", 2672)
    check(f"ladder: ended short for the look waiting ({calls(S)})", S.ended[n].times == 1 and S.ended[n].look.full is False
          and calls(S)[-1] == "SendSearchQuery" and S.lastQuery()[1] == 2318)

    # A page redraw cannot replace the player's waiting keyboard search.
    lua, S = fresh_world()
    S.look(2589)
    S.m.Search("linen")
    S.m.Browse(lua.table(words="silk"))
    S.answer("AUCTION_HOUSE_SHOW_ERROR", 7)
    assert S.browseSent.searchString == "linen"
    S.browse(lua.table(), True)
    S.answer("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert S.browseSent.searchString == "silk"

    # a browse asked while a look is out waits for it; the look's answer lets it go
    lua, S = fresh_world()
    S.look(2672)
    S.m.Browse(lua.table(words="linen"))
    check("browse behind a look: waits", calls(S) == ["SendSearchQuery"])
    S.commodity(2672, lua.table(), True)
    S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 2672)
    check("browse behind a look: sent after it", calls(S)[-1] == "SendBrowseQuery")
    S.browse(lua.table(lua.table(2589, 4611, 9)), True)
    S.answer("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    check("browse: read", S.m.Browsed()[2589].up == 4611 and S.m.Browsed()[2589].low == 9)
    check("browse: the bus told", "AH_BROWSED" in [S.sent[i + 1] for i in range(len(S.sent))])
    check("browse: its line in what is held", "BROWSED" in S.m.LiveText(2589) and "4611 up" in S.m.LiveText(2589))

    # a shelf's ask goes out as Blizzard's category's: its filters the query's itemClassFilters
    lua, S = fresh_world()
    S.m.Browse(lua.eval("{ filters = { { classID = 4, subClassID = 0, inventoryType = 11 } } }"))
    f = S.browseSent and S.browseSent.itemClassFilters
    check("browse: a shelf's filters sent as the category's", f is not None and f[1] is not None and f[1].classID == 4
          and f[1].subClassID == 0 and f[1].inventoryType == 11)

    # a browse of several batches: what it read joins Browsed() and the bus hears once, as it ends (a
    # batch at a time remade every list showing the catalogue: ten loading bars on one shelf); one the
    # house stops answering ends with what it read
    lua, S = fresh_world()
    S.m.Browse(lua.table(words="ring"))
    S.browse(lua.table(lua.table(11970, 3, 2000)), False)
    S.answer("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    S.event("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    S.browse(lua.table(lua.table(11970, 3, 2000), lua.table(14312, 1, 40000)), False)
    S.answer("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
    check("batches: nothing joined while more are coming", len(S.sent) == 0 and S.m.Browsed()[11970] is None)
    S.event("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    S.browse(lua.table(lua.table(11970, 3, 2000), lua.table(14312, 1, 40000), lua.table(9999, 2, 70)), True)
    S.answer("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
    check(f"batches: the bus told once, as the browse ended ({len(S.sent)})", len(S.sent) == 1 and S.m.Browsed()[9999].up == 2
          and S.m.Browsed()[11970].up == 3)
    lua, S = fresh_world()
    browse_err = []
    S.m.Browse(lua.table(words="ring"), lambda err, reason: browse_err.append(err))
    S.browse(lua.table(lua.table(11970, 3, 2000)), False)
    S.answer("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    S.tick(R.ANSWER + 0.1)
    check("batches: unanswered mid-browse fails cleanly without publishing partial Browsed",
          len(S.sent) == 0 and S.m.Browsed()[11970] is None and len(browse_err) == 1 and "did not answer" in str(browse_err[0]))

    # a browse with a newer one asked: it ends at the batch it has read, and the newer goes out
    lua, S = fresh_world()
    S.m.Browse(lua.table(words="ring"))
    S.set("ready", False)
    S.browse(lua.table(lua.table(11970, 3, 2000)), False)
    S.event("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    S.m.Browse(lua.table(words="band"))
    S.set("ready", True)
    S.event("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    check(f"newer: the older ended at its batch, the newer sent ({calls(S)})", calls(S) == ["SendBrowseQuery", "SendBrowseQuery"]
          and len(S.sent) == 1 and S.m.Browsed()[11970].up == 3)
    S.browse(lua.table(lua.table(14312, 1, 40000)), False)
    S.m.Browse(lua.table(words="ring"))
    S.answer("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    check(f"newer: a batch landing with a newer waiting ends it there ({calls(S)})", calls(S)[-1] == "SendBrowseQuery"
          and len(calls(S)) == 3 and S.m.Browsed()[14312].up == 1)

    # a silent house: the look ends after ANSWER seconds; the next waits for the throttle, then ends
    # unsent after WAIT seconds of nothing moving
    lua, S = fresh_world()
    a = S.look(2672)
    b = S.look(2318)
    S.tick(R.ANSWER + 0.1)
    check("silent: the sent look ended", S.ended[a].times == 1 and "did not answer" in S.ended[a].text)
    f = S.m.Failed(2672)
    check("silent: why it read nothing kept for the page", f is not None and "did not answer" in f.why)
    check("silent: the next not sent into the held throttle", calls(S) == ["SendSearchQuery"])
    S.tick(R.WAIT + 0.1)
    check("silent: the waiting look ended, unsent", S.ended[b].times == 1 and "not sent" in S.ended[b].text)
    S.event("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    check("silent: nothing left to send", calls(S) == ["SendSearchQuery"])
    check("silent: nothing into a busy throttle", not violations(S))

    # the throttle not ready from the start (Blizzard's own query out): nothing sent until it is
    lua, S = fresh_world()
    S.set("ready", False)
    a = S.look(2672)
    check("not ready: nothing sent", calls(S) == [])
    S.set("ready", True)
    S.event("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    check("not ready: sent once ready", calls(S) == ["SendSearchQuery"])

    # reads of several items, as the channel's `look` asks them: one text, a line each, why first when
    # a look failed; the house closed answers at once with what is held
    lua, S = fresh_world()
    got = []
    S.read(lua.table(2672, 2318), lambda t: got.append(t))
    S.commodity(2672, lua.table(lua.table(69, 40)), True)
    S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 2672)
    S.event("AUCTION_HOUSE_CLOSED")
    check(f"read: one text once all ended, no stale fallback on failure ({got})", len(got) == 1 and "69c x40" in got[0]
          and "closed first" in got[0] and "never read" not in got[0])
    S.set("house", None)
    got = []
    S.read(lua.table(2672), lambda t: got.append(t))
    check(f"read, closed: reports closed without appending stale live rows ({got})", len(got) == 1 and "open the auction house" in got[0]
          and "69c x40" not in got[0])
    check("read, closed: nothing sent", calls(S).count("SendSearchQuery") == 2 and not violations(S))

    # Looking / LookingItem stay true while loading, queued, and browsing equipment; Listed tracks
    # per-visit auctions and is invalidated by Stale() and newer searches; Read/Live merge equipment versions
    lua, S = fresh_world()
    g = lua.globals()
    g.HELD_DATA[2672] = False
    S.look(2672)
    check("looking: true while waiting on item data load", S.m.Looking(2672) is True)
    g.S_release(2672)
    S.look(2318)
    check("looking: true while queued behind another query", S.m.Looking(2318) is True)
    S.commodity(2672, lua.table(lua.table(50, 1)), True)
    S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 2672)
    S.commodity(2318, lua.table(lua.table(60, 1)), True)
    S.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 2318)
    check("looking: false once ended", S.m.Looking(2672) is False and S.m.Looking(2318) is False)

    # equipment browse: LookingItem is true during initial browse; Read & Live merge all versions; Listed prunes on Stale
    lua, S = fresh_world()
    S.listings(11970, lua.table(lua.table(2099, 5), lua.table(1990, 9), lua.table(1500)), True)
    got = []
    S.read(lua.table(11970), lambda t: got.append(t))
    check("lookingItem: true during equipment browse", S.m.LookingItem(11970) is True)
    S.browse(lua.table(lua.table(11970, 1, 2099, 5), lua.table(11970, 1, 1990, 9), lua.table(11970, 1, 1500)), True)
    S.answer("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    for suffix in (5, 9, 0):
        S.answer("ITEM_SEARCH_RESULTS_UPDATED", lua.table(itemID=11970, itemLevel=0, itemSuffix=suffix))
    check("read/live: equipment merges suffixed versions", len(got) == 1 and "1500c" in got[0] and "1990c" in got[0] and "2099c" in got[0])
    check("listed: auction recorded after item search", S.m.Listed(1) is not None)
    S.m.Stale(11970)
    check("listed: Stale atomically clears listed entries for the item", S.m.Listed(1) is None)


def schedule(rng):
    lua, S = fresh_world()
    R = lua.globals().WC.ReadModel
    ids = [2672, 2318, 4306]
    for i in ids:
        S.commodity(i, lua.table(lua.table(50 + i % 7, 3)), rng.random() < 0.6)
    for _ in range(rng.randint(1, 80)):
        a = rng.choice(["look", "look", "read", "browse", "answer", "answer", "answer", "ready", "tick", "tick",
                        "close", "stale"])
        if a == "look":
            S.look(rng.choice(ids))
        elif a == "read":
            S.read(lua.table(*rng.sample(ids, rng.randint(1, 3))), lambda t: None)
        elif a == "browse":
            S.m.Browse(lua.table(words="x"))
        elif a == "answer":
            o = S.out()
            kind = rng.choice(["COMMODITY_SEARCH_RESULTS_UPDATED", "COMMODITY_SEARCH_RESULTS_ADDED",
                               "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_FAILURE"])
            target = o.look if (o is not None and o.look is not None and rng.random() < 0.8) else rng.choice(ids)
            S.answer(kind, target)
        elif a == "ready":
            r = rng.random() < 0.5
            S.set("ready", r)
            if r:
                S.event("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
        elif a == "tick":
            S.tick(rng.choice([0.5, 2, 6, 12]))
        elif a == "close":
            S.event("AUCTION_HOUSE_CLOSED")
            S.set("house", None)
            for n in range(1, len(S.ended) + 1):
                check("schedule: a look left when the house closed", S.ended[n].times == 1)
            S.set("house", "Horde")
            S.event("AUCTION_HOUSE_SHOW")
        elif a == "stale":
            S.m.Stale(rng.choice(ids))
        for v in violations(S):
            check("schedule: " + v, False)
        for n in range(1, len(S.ended) + 1):
            check("schedule: a look ended twice", S.ended[n].times <= 1)
    # 4: with the house silent and the throttle held, every look ends in time
    S.set("ready", False)
    S.tick(R.WAIT + R.ANSWER + 1)
    S.tick(R.WAIT + R.ANSWER + 1)
    for n in range(1, len(S.ended) + 1):
        check("schedule: a look never ended", S.ended[n].times == 1)
    for v in violations(S):
        check("schedule: " + v, False)


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 300
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(10 ** 6)
    scenarios()
    rng = random.Random(seed)
    for _ in range(runs):
        schedule(rng)
    if failures:
        seen = sorted(set(failures))
        print(f"FAIL (seed {seed}): {len(failures)} failures, {len(seen)} kinds")
        for f in seen[:20]:
            print("  " + f)
        sys.exit(1)
    print(f"ok: scenarios and {runs} random schedules (seed {seed})")


if __name__ == "__main__":
    main()
