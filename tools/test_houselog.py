"""Market's recorder of the house's messages (addon/WowCompanion_Market/HouseLog.lua; python -I tools/guard.py
tools/test_houselog.py, needs lupa), on the shared scan stand-in of the game with Market.lua's real
scan. Raw events are logged as heard. Only the queue settles a send.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from wowsim.link import LINK_LUA
from wowsim.market import MARKET, load_scan, scan_world

THROTTLE = r"""
CLOCKT, READY = 100, true
GetTime = function() return CLOCKT end
C_AuctionHouse.IsThrottledMessageSystemReady = function() return READY end
-- the game's throttle says it sent each message, inside the call
C_AuctionHouse.ReplicateItems = function() FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT") end
C_AuctionHouse.SendSearchQuery = function() FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT") end
"""

CHECK = r"""
local queue = ...
local M, out = WC.Market, {}
local function frames() while #TIMERS > 0 do table.remove(TIMERS, 1)() end end
-- a visit: the scan sent, the throttle drops it, nothing answers before the house closes
FIRE("AUCTION_HOUSE_SHOW")
CLOCKT = 101
assert(M.Scan())
CLOCKT = 101.5
FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
CLOCKT = 130
FIRE("AUCTION_HOUSE_CLOSED")
out.dropped = WowCompanionMarketDB.houseLog[1]
-- the next: the scan and a look sent and answered (the look by its own item's results, not another's)
WowCompanionMarketDB.scanAsked = 0
LIST = { { 7, 1, 100 } }
CLOCKT = 200
FIRE("AUCTION_HOUSE_SHOW")
CLOCKT = 201
assert(M.Scan())
CLOCKT = 201.2
FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
FIRE("REPLICATE_ITEM_LIST_UPDATE")
frames()
CLOCKT = 210
local function look(id)
	queue.Add("look", id, function(ah) ah.SendSearchQuery({ itemID = id }, {}, true) end, function() end)
end
local function answer(id)
	local event = "COMMODITY_SEARCH_RESULTS_UPDATED"
	FIRE(event, id)
	queue.Done(id, event, id)
	queue.Pump()
end
look(2589)
CLOCKT = 210.3
answer(2590)
CLOCKT = 210.4
FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
answer(2589)
answer(2589)
answer(2589)
CLOCKT = 220
look(3000)
look(4000)
look(3000)
CLOCKT = 221
FIRE("AUCTION_HOUSE_SHOW_ERROR", 7)
CLOCKT = 225
answer(3000)
answer(4000)
CLOCKT = 225.5
answer(3000)
FIRE("AUCTION_HOUSE_CLOSED")
out.answered = WowCompanionMarketDB.houseLog[2]
out.scanRead = M.Latest("Horde") ~= nil
-- a visit a logout ends, then more visits than are kept; the player's listings as each list came: how
-- many, and whether the house had sent them all (one came empty before the answer, 2026-12-10)
FIRE("AUCTION_HOUSE_SHOW")
local owned, full = 0, false
C_AuctionHouse.GetNumOwnedAuctions = function() return owned end
C_AuctionHouse.HasFullOwnedAuctionResults = function() return full end
FIRE("OWNED_AUCTIONS_UPDATED")
owned, full = 5, true
FIRE("OWNED_AUCTIONS_UPDATED")
FIRE("PLAYER_LOGOUT")
out.logout = WowCompanionMarketDB.houseLog[3].ended
out.owned = WowCompanionMarketDB.houseLog[3].lines
for _ = 1, 30 do FIRE("AUCTION_HOUSE_SHOW") FIRE("AUCTION_HOUSE_CLOSED") end
out.kept = #WowCompanionMarketDB.houseLog
-- no house open: nothing recorded
FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
out.keptAfter = #WowCompanionMarketDB.houseLog
return out
"""


def reload_scan():
    lua = scan_world(unpack_returned_tuples=False)
    lua.execute(THROTTLE)
    queue = load_scan(lua)
    block = re.search(r"(?s)-- dev_load >>>.*?\n(.*?)-- <<< dev_load", LINK_LUA.read_text(encoding="utf-8"))
    rerun = lua.execute("local handlers={}\n" + block.group(1) + "\nreturn runFile")

    def reload(name):
        rerun(lua.compile((MARKET / name).read_text(encoding="utf-8")), MARKET.name)

    reload("Market.lua")
    lua.execute("""
        local queue = ...
        FIRE("AUCTION_HOUSE_SHOW")
        LIST = {{7, 1, 100}}
        assert(WC.Market.Scan() and queue.Out("scan"))
    """, queue)
    reload("HouseLog.lua")
    reload("Market.lua")
    lua.execute("""
        local queue = ...
        assert(WC.Market.ScanState().state == "requested")
        FIRE("REPLICATE_ITEM_LIST_UPDATE")
        while #TIMERS > 0 do table.remove(TIMERS, 1)() end
        assert(not queue.Out("scan") and WC.Market.Latest("Horde").n == 1)
        FIRE("AUCTION_HOUSE_CLOSED")
        assert(WowCompanionMarketDB.houseLog[1].sends:find("answer: REPLICATE_ITEM_LIST_UPDATE", 1, true))
    """, queue)


def main():
    reload_scan()
    lua = scan_world(unpack_returned_tuples=False)
    lua.execute(THROTTLE)
    queue = load_scan(lua)
    r = lua.execute(CHECK, queue)
    fails = []
    d, a = r.dropped, r.answered
    if not d:
        fails.append("the dropped scan's visit was not kept")
    else:
        if d.sends != "#1 1.00 ReplicateItems ready | throttle: THROTTLED_SENT +0.00, THROTTLED_DROPPED +0.50 | answer: AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED +0.50":
            fails.append(f"the dropped scan's send: {d.sends!r}")
        if d.lines != "0.00 SHOW\n1.00 >ReplicateItems ready\n1.00 THROTTLED_SENT\n1.50 THROTTLED_DROPPED\n30.00 CLOSED":
            fails.append(f"the dropped scan's timeline: {d.lines!r}")
        if d.ended != "closed" or d.house != "Horde" or d.who != "Tester":
            fails.append(f"the dropped scan's visit: ended {d.ended}, house {d.house}, who {d.who}")
    if not a:
        fails.append("the answered visit was not kept")
    else:
        sends = a.sends.split("\n")
        want = ["#1 1.00 ReplicateItems ready | throttle: THROTTLED_SENT +0.00, THROTTLED_RESPONSE +0.20 | answer: REPLICATE_ITEM_LIST_UPDATE +0.20",
                "#2 10.00 SendSearchQuery 2589 ready | throttle: THROTTLED_SENT +0.00, THROTTLED_RESPONSE +0.40 | answer: COMMODITY_SEARCH_RESULTS_UPDATED 2589 +0.40",
                "#3 20.00 SendSearchQuery 3000 ready | throttle: THROTTLED_SENT +0.00 | answer: AUCTION_HOUSE_SHOW_ERROR 7 +1.00",
                "#4 21.00 SendSearchQuery 4000 ready | throttle: THROTTLED_SENT +0.00 | answer: COMMODITY_SEARCH_RESULTS_UPDATED 4000 +4.00",
                "#5 25.00 SendSearchQuery 3000 ready | throttle: THROTTLED_SENT +0.00 | answer: COMMODITY_SEARCH_RESULTS_UPDATED 3000 +0.50"]
        if sends != want:
            fails.append(f"the answered sends: {sends!r}")
        if "COMMODITY_SEARCH_RESULTS_UPDATED 2589 x3" not in a.lines:
            fails.append(f"a run of one event is not one line: {a.lines!r}")
    if not r.scanRead:
        fails.append("the scan was not read as before")
    if r.logout != "logout":
        fails.append(f"a visit a logout ended: {r.logout!r}")
    if "OWNED_AUCTIONS_UPDATED 0 partial\n" not in (r.owned or "") or "OWNED_AUCTIONS_UPDATED 5 full" not in (r.owned or ""):
        fails.append(f"the listings' lists: {r.owned!r}")
    if r.kept != 20 or r.keptAfter != 20:
        fails.append(f"visits kept: {r.kept} then {r.keptAfter}, not the last 20")
    for f in fails:
        print("FAIL", f)
    print("house log: sends, the throttle's word and answers kept per visit: " + ("ok" if not fails else f"{len(fails)} problems"))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
