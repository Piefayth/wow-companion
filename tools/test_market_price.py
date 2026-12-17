"""The price capability from the house's reads (python -I tools/guard.py tools/test_market_price.py [runs] [seed];
needs lupa): WowCompanion_Market's Market.lua and Price.lua on random newest reads of a house.
auction(itemID) is the cheapest listing each of any version; auction(link) of a weapon or armour
the cheapest of that exact version (its bonus IDs), of any other item of any version; when the read
lists none, the item's usual price (Evidence's normal) for an item ID or a one-version item, never
for an unlisted gear version. kind(link) is "<id>" or "<id>:<bonuses>" for gear with bonuses, and
Market.Bonuses reads a link's bonus IDs as the scans write them. Loot valuation uses
confirmed fills, then one stack of depth in the untruncated book.
"""
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402
import scan_math as pc  # noqa: E402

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
CLASS, STACK = {}, {}
C_Item = { GetItemMaxStackSizeByID = function(id) return STACK[id] end, GetItemInfoInstant = function(id) return id, nil, nil, nil, nil, CLASS[id] end }
UnitFactionGroup = function() return "Horde" end
providers = {}
WC.Provide = function(cap, name, impl) providers[cap] = impl end
"""


def link(item, bonuses):
    # item:id:enchant:gem1-4:suffix:unique:level:spec:modifiers:context:count:bonus...
    fields = [str(item), "", "", "", "", "", "", "", "", "", "", "", str(len(bonuses))] + [str(b) for b in bonuses]
    return "|cff1eff00|Hitem:%s|h[x]|h|r" % ":".join(fields)


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 300
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(1 << 30)
    rnd = random.Random(seed)
    lua = luagame.runtime(unpack_returned_tuples=False)
    lua.execute(STANDIN)
    for f in ("Market.lua", "Price.lua"):
        lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Market", f), encoding="utf-8").read())
    g = lua.globals()
    price, market = g.providers["price"], g.providers["market"]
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
    # One book for both implementations. Stack depth can be beyond the display's eight rungs.
    g.STACK = lua.table_from({5: 20, 6: 1, 7: 20, 8: 20, 9: 20})
    books = {5: [(1, 713), (111, 111 * 1406), (1, 713), (7, 7 * 1405), (30, 0)],
             6: [(1, 400), (1, 50)], 7: [(1, 50), (2, 201)], 8: [(2, 0)],
             9: [(1, p) for p in range(21, 0, -1)], 10: [(1, 500)]}
    g.BOOK = lua.table_from({i: ";".join(f"{n},{b},2" for n, b in rows) for i, rows in books.items()})
    lua.execute("local scan = { taken = 123, items = BOOK }; WC.Market.Latest = function() return scan end")
    value_of = lua.eval("function(id) return (providers.price.valuation(id)) end")
    for i, expected in {5: 1406, 6: 50, 7: 100.5, 8: None, 9: 20, 10: None}.items():
        value, basis = pc.valuation([(n, b, 2) for n, b in books[i]], g.STACK[i], None)
        assert value == expected == value_of(i), i
        if i == 7:
            assert basis == "thin 3/20" and price.valuation(i)[3:] == ("Thin", 3, 20)
    lua.execute("""
        local p = providers.price
        WowCompanionMarketDemand = { at = 456, Horde = { [5] = { clearing = 1440.25 } } }
        local price, house, at = p.valuation(5)
        assert(price == 1440.25 and house == "Horde" and at == 456 and p.auction(5) == 713)
        assert(p.valuation(5, "Alliance") == 1406)
        WowCompanionMarketDemand = nil
        WC.Market.Latest = function() return { taken = 789, items = { [5] = "20,30000,2" } } end
        assert(p.valuation(5) == 1500)
    """)
    # the market block: what left the house is never called sold, reads by weekday, a house unread says so
    lua.execute("""
        date, time = date or os.date, time or os.time
        WC.Style = { Money = function(c) return c .. "c" end, Count = function(n) return tostring(n) end, Ago = function() return "1 h ago" end }
        WC.Market.Home = function() return "Horde" end
        WC.Market.Open = function() return nil end
        WC.Market.Latest = function() return { taken = 1796900000, items = { [5] = '20,2000,2;10,1500,2' } } end
        WC.Market.Evidence = function() return { normal = 120, sold = 110, gone = 30, perDay = 15, days = 2 } end
        WC.Market.Series = function() return { { taken = 1796900000, low = 100 }, { taken = 1796900000 + 86400, low = 120 },
            { taken = 1796900000 + 7 * 86400, low = 140 }, { taken = 1796900000 + 86400 + 3600 } } end
    """)
    said, counted = {}, {}
    for l in market.lines(5, "Horde").values():
        said[l.text] = l.value if l.value is not None else True
        counted[l.text] = l.count
    wday = lambda t: lua.eval('function(t) return date("%A", t) end')(t)
    want = {"HORDE MARKET": "1 h ago", "Floor": "100c", "Stack depth": "100c", "Usual": "120c", "Listed": "30 (2)", "Left the house": "30 in 2 d",
            "Left at (median)": "110c", "Sold, expired or cancelled": True}
    for k, v in want.items():
        if said.get(k) != v:
            problems.append("market lines: %s is %s, wanted %s" % (k, said.get(k), v))
    # a row a weekday: the reads and the median of their floors (a read with none listed counts, no floor)
    first, second = wday(1796900000), wday(1796900000 + 86400)
    if (counted.get(first), said.get(first)) != ("2 reads", "120c") or (counted.get(second), said.get(second)) != ("2 reads", "120c")             or "FLOOR BY WEEKDAY" not in said or "Reads by weekday" in said:
        problems.append("market lines: by weekday %s %s, %s %s" % (counted.get(first), said.get(first), counted.get(second), said.get(second)))
    lua.execute("""
        WC.Market.Latest = function() return { taken = 1796900000, items = { [5] = '3,0,2' } } end
        WC.Market.Series = function() return { { taken = 1796900000 } } end
    """)
    bid = market.item(5)
    assert bid.floor is None and (bid.auctions, bid.listed, bid.bidOnly) == (1, 3, 3)
    facts = {row.text: row.value for row in market.lines(5).values()}
    assert facts["Floor"] == "Bid only" and "Usual" not in facts
    lua.execute("WC.Market.Latest = function() return nil end")
    unread = [l.text for l in market.lines(5, "Horde").values()]
    if "No read of this house yet" not in unread:
        problems.append("market lines: an unread house says %s" % unread)
    for p in problems[:30]:
        print("FAIL", p)
    print("%d runs, seed %d: %s" % (runs, seed, "%d problems" % len(problems) if problems else "ok"))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
