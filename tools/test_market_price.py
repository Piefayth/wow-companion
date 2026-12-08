"""The price capability from the house's reads (python -I tools/test_market_price.py [runs] [seed];
needs lupa): WowCompanion_Market's Market.lua and Price.lua on random newest reads of a house.
auction(itemID) is the cheapest listing each of any version; auction(link) of a weapon or armour
the cheapest of that exact version (its bonus IDs), of any other item of any version; when the read
lists none, the item's usual price (Evidence's normal) for an item ID or a one-version item, never
for an unlisted gear version. kind(link) is "<id>" or "<id>:<bonuses>" for gear with bonuses, and
Market.Bonuses reads a link's bonus IDs as the scans write them.
"""
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402, F401
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)
from lupa import lua51  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
STANDIN = r"""
local any = setmetatable({}, { __index = function() return function() end end })
WC = { Saved = function() end, House = { Here = function() return "Horde" end, Cut = function() return 0.05 end },
	Say = function() end, Send = function() end, Stats = { Middle = function() return nil end } }
WowCompanionMarketDB = {}
CreateFrame = function() return any end
C_AuctionHouse = any
C_Timer = { After = function() end }
Enum = { ItemClass = { Weapon = 2, Armor = 4 } }
CLASS = {}
C_Item = { GetItemInfoInstant = function(id) return id, nil, nil, nil, nil, CLASS[id] end }
UnitFactionGroup = function() return "Horde" end
providers = {}
WC.Provide = function(cap, name, impl) providers[name] = impl end
"""


def link(item, bonuses):
    # item:id:enchant:gem1-4:suffix:unique:level:spec:modifiers:context:count:bonus...
    fields = [str(item), "", "", "", "", "", "", "", "", "", "", "", str(len(bonuses))] + [str(b) for b in bonuses]
    return "|cff1eff00|Hitem:%s|h[x]|h|r" % ":".join(fields)


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 300
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(1 << 30)
    rnd = random.Random(seed)
    lua = lua51.LuaRuntime()
    lua.execute(STANDIN)
    for f in ("Market.lua", "Price.lua"):
        lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Market", f), encoding="utf-8").read())
    g = lua.globals()
    price = g.providers["Market"]
    problems = []
    for run in range(runs):
        items, truth = {}, {}
        g.CLASS = lua.table()
        normals = {}
        for item in range(1, 7):
            gear = rnd.random() < 0.5
            if gear:
                g.CLASS[item] = rnd.choice([2, 4])
            versions = [()] + ([(rnd.randint(1, 900),), (rnd.randint(1, 900), rnd.randint(1, 900))] if gear else [])
            rows = []
            for _ in range(rnd.randint(0, 6)):
                v = rnd.choice(versions)
                count, each = rnd.randint(1, 20), rnd.randint(1, 50000)
                row = "%d,%d,%d" % (count, count * each, rnd.randint(1, 4))
                if v:
                    row += "," + ":".join(map(str, v))
                rows.append(row)
                truth.setdefault((item, v), []).append(each)
                truth.setdefault((item, None), []).append(each)
            if rows:
                items[item] = ";".join(rows)
            if rnd.random() < 0.6:
                normals[item] = rnd.randint(1, 60000)
            truth[(item, "versions")] = versions
        g.WC.Market.Latest = lua.eval("function(items) return function() return { taken = 1, items = items } end end")(
            lua.table_from(items))
        g.WC.Market.Evidence = lua.eval(
            "function(n) return function(_, id) return n[id] and { normal = n[id] } or nil end end")(lua.table_from(normals))
        where = "run %d" % run
        for item in range(1, 7):
            got = price.auction(item)
            want = min(truth[(item, None)]) if (item, None) in truth else normals.get(item)
            if got != want:
                problems.append("%s: auction(%d) %s, wanted %s" % (where, item, got, want))
            for v in truth[(item, "versions")]:
                l = link(item, v)
                got = price.auction(l)
                gear = g.CLASS[item] is not None
                key = v if gear else None
                if (item, key) in truth:
                    want = min(truth[(item, key)])
                elif gear and v:
                    want = None
                else:
                    want = normals.get(item)
                if got != want:
                    problems.append("%s: auction(link %d %s) %s, wanted %s" % (where, item, v, got, want))
                k = price.kind(l)
                wk = "%d:%s" % (item, ":".join(map(str, v))) if gear and v else str(item)
                if k != wk:
                    problems.append("%s: kind(%d %s) %s, wanted %s" % (where, item, v, k, wk))
                b = g.WC.Market.Bonuses(l)
                if b != (":".join(map(str, v)) if v else None):
                    problems.append("%s: Bonuses(%d %s) %s" % (where, item, v, b))
    # an item the game has not cached (its item key unanswered): priced at once by its link's version
    lua.execute("C_AuctionHouse.GetItemKeyInfo = function() return nil end")
    g.WC.Market.Latest = lua.eval("function() return { taken = 1, items = { [77] = '1,500,2,5;1,300,2' } } end")
    l77, plain = link(77, [5]), link(77, [])
    got = (price.auction(l77), price.kind(l77), price.auction(plain), price.kind(plain))
    if got != (500, "77:5", 300, "77"):
        problems.append("an item not yet cached: %s, wanted its version priced at once (500, 77:5, 300, 77)" % (got,))
    for p in problems[:30]:
        print("FAIL", p)
    print("%d runs, seed %d: %s" % (runs, seed, "%d problems" % len(problems) if problems else "ok"))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
