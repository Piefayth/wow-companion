"""The Auction tab's rules (python -I tools/test_auction_tab.py [runs] [seed]; needs lupa).

Selling, its price along the ladder held: AuctionTab.lua's steps on random ladders and usual bands
(the window design, 3.3: left and right put the asking price just under the next seller up or down,
past the ladder's ends onto the usual band's). The steps rise, each once; every seller's price has a
step one copper under it; a step from a price goes to the nearest step past it that way, and stays
at the ends.

Buying (AuctionBuy.lua, the AH browse and buy design, section 6): a ladder read from a scan is its
listings' unit prices, like prices together, cheapest first, every unit kept; a choice through a rung
buys every unit above it and all of it; trimming moves one unit at a time, onto the next rung past a
rung's end and back, never past the ends or a plan's last rung; the sum is what the house would sell
(cheapest first) for that many; a choice for n units sums to n (or all there is); the plan's last rung
is the last at or under its limit. Versions group listings by their bonuses, every unit counted, each
its cheapest. Finding is exact: every typed word starts one of the name's words, the whole name
first, a match at the name's start next; the order is match, units a day, name, ID. The house's named
refusals are said in words.
"""
import os
import random
import sys

from lupa import lua51

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
STANDIN = r"""
WC = { Companion = { AddTab = function() end }, AuctionMoney = function(c) return tostring(c) end,
	-- a count as the game groups it (BreakUpLargeNumbers)
	Style = { Count = function(n)
		local s = tostring(math.floor(n + 0.5))
		while true do
			local k
			s, k = s:gsub("^(%d+)(%d%d%d)", "%1,%2")
			if k == 0 then return s end
		end
	end } }
MODULES = {}
WC.Module = function(name)
	local m = setmetatable({}, { __index = function() return function() end end })
	MODULES[name] = m
	return m
end
CreateFrame = function() return setmetatable({}, { __index = function() return function() end end }) end
UIParent = {}
"""


def buying(lua, rnd, runs):
    B = lua.eval("WC.AuctionBuy")
    problems = []
    tolist = lambda t: [t[i] for i in range(1, len(t) + 1)] if t else []
    for run in range(runs):
        where = "buying run %d" % run
        listings = [(rnd.randint(1, 20), rnd.randint(1, 5000)) for _ in range(rnd.randint(0, 15))]
        raw = ";".join("%d,%d,%d%s" % (c, e * c, rnd.randint(1, 4), (",%d:%d" % (rnd.randint(1, 3), rnd.randint(1, 9)) if rnd.random() < 0.5 else "")) for c, e in listings)
        rungs = B.FromScan(raw)
        rs = [(r.each, r["count"]) for r in tolist(rungs)]
        want = {}
        for c, e in listings:
            want[e] = want.get(e, 0) + c
        if rs != sorted(want.items()):
            problems.append("%s: the ladder %s from listings %s" % (where, rs, listings))
            continue
        units = sum(c for _, c in rs)
        flat = [e for e, c in rs for _ in range(c)]
        if rs:
            last = rnd.randint(1, len(rs)) if rnd.random() < 0.3 else None
            top = last or len(rs)
            sel = B.Through(rungs, rnd.randint(1, len(rs) + 2), last)
            if sel.r > top or sel.k != rs[sel.r - 1][1]:
                problems.append("%s: through gave %d,%d" % (where, sel.r, sel.k))
            for _ in range(30):
                n, total, dearest = B.Sum(rungs, sel)
                if n != sum(c for _, c in rs[:sel.r - 1]) + sel.k or total != sum(flat[:n]) or dearest != rs[sel.r - 1][0]:
                    problems.append("%s: the sum of %d,%d is %s,%s,%s" % (where, sel.r, sel.k, n, total, dearest))
                    break
                d = rnd.choice((-1, 1))
                nxt = B.Trim(rungs, sel, d, last)
                n2 = B.Sum(rungs, nxt)[0]
                capped = sum(c for _, c in rs[:top])
                if n2 != max(1, min(capped, n + d)):
                    problems.append("%s: trimming %d from %d units gave %d" % (where, d, n, n2))
                    break
                sel = nxt
            for _ in range(5):
                k = rnd.randint(1, units + 5)
                got = B.Sum(rungs, B.ForUnits(rungs, k, last))[0]
                if got != min(k, sum(c for _, c in rs[:top])):
                    problems.append("%s: %d units chose %d" % (where, k, got))
            limit = rnd.randint(1, 6000)
            if B.Upto(rungs, limit) != len([1 for e, _ in rs if e <= limit]):
                problems.append("%s: up to %d" % (where, limit))
        vers = {}
        for part in raw.split(";") if raw else []:
            f = part.split(",")
            b = f[3] if len(f) > 3 else ""
            c, e = int(f[0]), int(f[1]) // int(f[0])
            v = vers.setdefault(b, [0, None])
            v[0] += c
            v[1] = e if v[1] is None else min(v[1], e)
        got = {v.bonus: (v["count"], v.cheapest) for v in tolist(B.Versions(raw))}
        if got != {k: tuple(v) for k, v in vers.items()}:
            problems.append("%s: versions %s, want %s" % (where, got, vers))
    for name, query, want in [("Heavy Leather", "heavy leather", 1), ("Heavy Leather", "hea", 2), ("Heavy Leather", "lea", 3),
                              ("Heavy Leather Ball", "heavy leather", 2), ("Heavy Leather", "heavyx", None), ("Heavy Leather", "", None),
                              ("Pattern: Heavy Leather", "heavy pat", 3), ("Pattern: Heavy Leather", "pat heavy", 2), ("Light Hide", "leather", None)]:
        if B.Match(name, query) != want:
            problems.append("match %r %r gave %s, want %s" % (name, query, B.Match(name, query), want))
    items = [lua.table_from({"id": i, "name": rnd.choice(["A", "B", "C"]), "match": rnd.randint(1, 3), "perDay": rnd.choice([0, 1, 5])}) for i in range(1, 40)]
    t = lua.table_from(items)
    lua.globals().table.sort(t, B.Before)
    got = [(x.match, -x.perDay, x.name, x.id) for x in tolist(t)]
    if got != sorted(got):
        problems.append("the found order is not match, units a day, name, ID")
    if B.Refused(3, lua.table_from({3: "ItemNotFound"})) != "Gone: sold or cancelled" or "7" not in B.Refused(7, None):
        problems.append("a refusal is not said in words")
    return problems


def scan_words(lua):
    """The Scan door's words: its age said once (the door's value), the facts' counts grouped as the
    game groups them, and no word of the companion's own workings."""
    lua.execute("""
    local now = time and time() or os.time()
    time = time or os.time
    MARKET_OPEN = false
    WC.Market = {
        Open = function() return MARKET_OPEN and "Horde" end, Home = function() return "Horde" end,
        Reading = function() return nil end, ScanWait = function() return 0 end,
        Latest = function(h, own) return own and { taken = now - 15 * 3600, n = 314074 } or { taken = now - 56 * 60 } end,
    }""")
    m = lua.eval("MODULES.AuctionTab")
    out = []
    for open_ in (False, True):
        lua.execute("MARKET_OPEN = %s" % ("true" if open_ else "false"))
        line = m.scanLine()
        if "ago" in line or "min" in line and "next" not in line:
            out.append("the Scan door's line repeats its age: %r" % line)
    facts = [str(v) for v in m.scanFacts().values()]
    if not any("314,074 listings" in f for f in facts):
        out.append("the scan's listings not grouped: %s" % facts)
    if any("watcher" in f or "companion" in f for f in facts):
        out.append("the facts name the companion's workings: %s" % facts)
    return out


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 500
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(1 << 30)
    rnd = random.Random(seed)
    lua = lua51.LuaRuntime()
    lua.execute(STANDIN)
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Bags", "AuctionBuy.lua"), encoding="utf-8").read())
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
    problems += buying(lua, rnd, runs)
    problems += scan_words(lua)
    for p in problems[:30]:
        print("FAIL", p)
    print("%d runs, seed %d: %s" % (runs, seed, "%d problems" % len(problems) if problems else "ok"))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
