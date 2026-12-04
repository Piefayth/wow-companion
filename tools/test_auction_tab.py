"""Auction's Selling, its price along the ladder held (python -I tools/test_auction_tab.py [runs]
[seed]; needs lupa): AuctionTab.lua's steps on random ladders and usual bands (the window design,
3.3: left and right put the asking price just under the next seller up or down, past the ladder's
ends onto the usual band's). The steps rise, each once; every seller's price has a step one copper
under it; a step from a price goes to the nearest step past it that way, and stays at the ends.
"""
import os
import random
import sys

from lupa import lua51

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
STANDIN = r"""
WC = { Companion = { AddTab = function() end }, Style = {}, AuctionMoney = function(c) return tostring(c) end }
WC.Module = function() return setmetatable({}, { __index = function() return function() end end }) end
CreateFrame = function() return setmetatable({}, { __index = function() return function() end end }) end
UIParent = {}
"""


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 500
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(1 << 30)
    rnd = random.Random(seed)
    lua = lua51.LuaRuntime()
    lua.execute(STANDIN)
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Bags", "AuctionTab.lua"), encoding="utf-8").read())
    steps, step_from = lua.eval("WC.AuctionSteps.steps"), lua.eval("WC.AuctionSteps.stepFrom")
    problems = []
    for run in range(runs):
        ladder = sorted({rnd.randint(2, 50000) for _ in range(rnd.randint(0, 12))})
        f = {"ladder": lua.table_from([lua.table_from({"each": e, "count": rnd.randint(1, 40)}) for e in ladder])}
        if rnd.random() < 0.8:
            lo = rnd.randint(1, 40000)
            f["usualLo"], f["usualHi"] = lo, lo + rnd.randint(0, 20000)
        ft = lua.table_from(f)
        s = list(steps(ft).values())
        where = "run %d" % run
        if s != sorted(set(s)):
            problems.append("%s: the steps do not rise each once: %s" % (where, s))
            continue
        for e in ladder:
            if max(1, e - 1) not in s:
                problems.append("%s: no step just under the seller at %d" % (where, e))
        for _ in range(5):
            each = rnd.randint(1, 80000)
            up, down = step_from(ft, each, 1), step_from(ft, each, -1)
            above = [v for v in s if v > each]
            below = [v for v in s if v < each]
            if up != (above[0] if above else each):
                problems.append("%s: up from %d went to %d" % (where, each, up))
            if down != (below[-1] if below else each):
                problems.append("%s: down from %d went to %d" % (where, each, down))
    for p in problems[:30]:
        print("FAIL", p)
    print("%d runs, seed %d: %s" % (runs, seed, "%d problems" % len(problems) if problems else "ok"))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
