"""What waits on an item, and the notice of its arrival (python -I tools/guard.py tools/test_item_asks.py; needs lupa).

Core's ItemNames.lua (WC.ItemAsk, ITEM_ARRIVED) and a tool page of Core's, on the Counter's stand-in of
the game:
  - a burst of answers in one frame (a scan's gear, a catalogue's names) is one ITEM_ARRIVED naming
    them all, told at the frame, never one notice (one full redraw of the errand tracker) each;
  - an ask the game leaves unanswered (ANSWER seconds since it was asked, the game answering no ask
    meanwhile) ends: ITEM_ARRIVED says it (ok false), WC.ItemAsk is false for it from then on and the
    game is not asked again, so a scan waiting on its link settles instead of waiting until the house
    closes; an ask waits on while the game is still answering others; an answer that comes after the
    end still arrives;
  - a row's tooltip shown before the game sent its item ("Retrieving item information") is set again
    as the item arrives: what shows it waits on it, so its arrival is told.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from wowsim.market import load_errands_route as load  # noqa: E402

WALK = r"""
local out = {}
local function frame() for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end end
local arrivals
for _, r in ipairs(REGIONS) do if r.events and r.events.GET_ITEM_INFO_RECEIVED and r.scripts.OnEvent then arrivals = r end end
local function answer(id, ok) arrivals.scripts.OnEvent(arrivals, "GET_ITEM_INFO_RECEIVED", id, ok) end
local notices = {}
WC.Module("ItemAsksTest"):On("ITEM_ARRIVED", function(ids) notices[#notices + 1] = ids end)
local function said(ids)
	local t = {}
	for id, ok in pairs(ids) do t[#t + 1] = id .. "=" .. tostring(ok) end
	table.sort(t)
	return table.concat(t, ",")
end
-- a burst: fifty asked, fifty answered in one frame
for id = 5001, 5050 do assert(WC.ItemAsk(id)) end
for id = 5001, 5050 do NAMES[id] = "Ware " .. id answer(id, true) end
out.burst_before_frame = #notices
frame()
local n = 0
for _ in pairs(notices[1] or {}) do n = n + 1 end
out.burst = ("%d notice(s), %d ids"):format(#notices, n)
notices = {}
-- an ask left unanswered, while another is answered: it waits while the game answers
local t0 = BASE
assert(WC.ItemAsk(6001))
BASE = t0 + 8
assert(WC.ItemAsk(6002))
frame()
BASE = t0 + 12
NAMES[6002] = "Answered" answer(6002, true)
frame()
out.waits_while_answering = said(notices[1] or {}) .. " | " .. tostring(WC.ItemAsk(6001))
notices = {}
BASE = t0 + 21
frame()
out.still_waiting = #notices
BASE = t0 + 23
frame()
local asks = ASKS or 0
out.unanswered = said(notices[1] or {}) .. " | " .. tostring(WC.ItemAsk(6001)) .. " | asked again " .. ((ASKS or 0) - asks)
notices = {}
-- its answer after the end: it still arrives
NAMES[6001] = "Late" answer(6001, true)
frame()
out.late = said(notices[1] or {})
notices = {}

assert(WC.ItemAsk(6003))
answer(6003, false)
frame()
assert(not WC.ItemAsk(6003))
BASE = BASE + 10
assert(WC.ItemAsk(6003))
NAMES[6003] = "Recovered"
answer(6003, true)
frame()
assert(WC.ItemName(6003) == "Recovered")
notices = {}
-- A base tooltip and its numeric ID share one validation. A suffix needs its own.
local info, reads = C_Item.GetItemInfo, {}
C_Item.GetItemInfo = function(item)
	reads[item] = (reads[item] or 0) + 1
	return "Loaded"
end
assert(WC.ItemAsk(6004) and WC.ItemAsk("item:6004") and WC.ItemAsk("item:6004::::::2"))
answer(6004, true)
assert(reads[6004] == 1 and not reads["item:6004"] and reads["item:6004::::::2"] == 1)
C_Item.GetItemInfo = info
frame()
notices = {}
-- a row's tooltip shown before the game sent its item: set again as it arrives
local P = CreateFrame("Frame")
P.host = { head = CreateFrame("Frame", nil, P) }
local home = { id = "home", title = "Home", layout = "full",
	items = function() return { { key = "a", name = "A ware", kind = "thing", tip = "item:7001" } } end }
local tool = WC.ToolPage(P, home, "Asks")
for _, h in ipairs(P.hooks.OnShow or {}) do h(P) end
WC.Mouse = function() return false end
tool.chosen = "a"
tool:Draw()
frame()
local row = tool.list:RowOf("a")
local sets = GameTooltip.sets or 0
out.tip_shown = TIP(row)
NAMES[7001] = "A ware"
answer(7001, true)
frame() frame()
out.tip_set_again = (GameTooltip.sets or 0) - sets
return out
"""


def main():
    lua = load()
    out = lua.execute(WALK)
    got = {k: out[k] for k in out}
    want = {
        "burst_before_frame": 0,
        "burst": "1 notice(s), 50 ids",
        "waits_while_answering": "6002=true | true",
        "still_waiting": 0,
        "unanswered": "6001=false | false | asked again 0",
        "late": "6001=true",
        "tip_shown": "item:7001",
        "tip_set_again": 1,
    }
    bad = [f"{k}: {got.get(k)!r}, want {v!r}" for k, v in want.items() if got.get(k) != v]
    if bad:
        print("FAIL item asks:\n  " + "\n  ".join(bad))
        return 1
    print("item asks: a burst of answers is one notice a frame; an unanswered ask ends and is not asked "
          "again, a late answer still arrives; a row's tooltip waiting on its item is set again as it comes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
