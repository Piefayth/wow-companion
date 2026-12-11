"""Market's recorder of the house's messages (addon/WowCompanion_Market/HouseLog.lua; python -I tools/guard.py
tools/test_houselog.py, needs lupa), on test_market_scan.py's stand-in of the game with Market.lua's real
scan: a scan sent into a throttle that drops it is kept with the throttle's word and no answer; a scan
and a look sent and answered are kept with their answers (a look's of its own item alone, and of the
latest send of its kind: one unanswered before it is retired, its answer none); the scan is
read as before; a visit left open by a logout is kept; only the last visits are kept.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402
from test_market_scan import ROOT, STANDIN  # noqa: E402

MARKET = os.path.join(ROOT, "addon", "WowCompanion_Market")

# every frame its own handler, each event fired to all (the stand-in's one shared frame held only the last)
FRAMES = r"""
HANDLERS, CLOCKT, READY = {}, 100, true
GetTime = function() return CLOCKT end
UnitName = function() return "Tester" end
geterrorhandler = function() return error end
CreateFrame = function()
	local fr = {}
	function fr:RegisterEvent() end
	function fr:SetScript(_, fn) HANDLERS[#HANDLERS + 1] = fn end
	return fr
end
function FIRE(event, ...)
	for _, fn in ipairs(HANDLERS) do fn(nil, event, ...) end
end
C_AuctionHouse.IsThrottledMessageSystemReady = function() return READY end
-- the game's throttle says it sent each message, inside the call
C_AuctionHouse.ReplicateItems = function() FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT") end
C_AuctionHouse.SendSearchQuery = function() FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT") end
"""

CHECK = r"""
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
local ah = WC.HouseLog.Wrap(C_AuctionHouse)
READY = false
ah.SendSearchQuery({ itemID = 2589 }, {}, true)
CLOCKT = 210.3
FIRE("COMMODITY_SEARCH_RESULTS_UPDATED", 2590)
CLOCKT = 210.4
FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
FIRE("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
FIRE("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
FIRE("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
-- a look left unanswered, then the same look again, a look of another item between: the answer is the
-- later one's, the first's none (it was credited to the first, and the one answered logged as dropped)
CLOCKT = 220
ah.SendSearchQuery({ itemID = 3000 }, {}, true)
CLOCKT = 221
ah.SendSearchQuery({ itemID = 4000 }, {}, true)
CLOCKT = 225
ah.SendSearchQuery({ itemID = 3000 }, {}, true)
CLOCKT = 225.5
FIRE("COMMODITY_SEARCH_RESULTS_UPDATED", 3000)
FIRE("COMMODITY_SEARCH_RESULTS_UPDATED", 4000)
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


def main():
    lua = luagame.runtime(unpack_returned_tuples=False)
    lua.execute(STANDIN)
    lua.execute(FRAMES)
    for name in ("HouseLog.lua", "Market.lua"):
        lua.execute(open(os.path.join(MARKET, name), encoding="utf-8").read())
    r = lua.execute(CHECK)
    fails = []
    d, a = r.dropped, r.answered
    if not d:
        fails.append("the dropped scan's visit was not kept")
    else:
        if d.sends != "#1 1.00 ReplicateItems ready | throttle: THROTTLED_SENT +0.00, THROTTLED_DROPPED +0.50 | answer: none":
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
                "#2 10.00 SendSearchQuery 2589 busy | throttle: THROTTLED_SENT +0.00, THROTTLED_RESPONSE +0.40 | answer: COMMODITY_SEARCH_RESULTS_UPDATED 2589 +0.40",
                "#3 20.00 SendSearchQuery 3000 busy | throttle: THROTTLED_SENT +0.00 | answer: none",
                "#4 21.00 SendSearchQuery 4000 busy | throttle: THROTTLED_SENT +0.00 | answer: COMMODITY_SEARCH_RESULTS_UPDATED 4000 +4.50",
                "#5 25.00 SendSearchQuery 3000 busy | throttle: THROTTLED_SENT +0.00 | answer: COMMODITY_SEARCH_RESULTS_UPDATED 3000 +0.50"]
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
