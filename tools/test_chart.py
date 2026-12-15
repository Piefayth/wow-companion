"""The window's chart part's drawing, held (python -I tools/guard.py tools/test_chart.py [runs] [seed]; needs lupa):
WC.ChartLayout (addon/WowCompanion/Chart.lua) on random reads. Every read inside the range that
found a price is one dot, inside the plot, at its time and price; a read that found none is no dot
(a gap, never a line: nothing joins two dots); no read outside the range is drawn; the price line
and every dot sit between the scale's ends; the bars of what left stay in the strip under the
prices, the tallest the most that left at a read in range.
"""
import random
import sys

from wowsim.client import WoWSim, load_addon_files


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 300
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(1 << 30)
    rnd = random.Random(seed)
    sim = WoWSim(addons=["WowCompanion"])
    boot = sim.boot()
    assert not boot.lua_errors, boot.lua_errors
    lua = sim.lua
    lua.execute("""
        HarvestChecklist = {
            Sources={Market=function() return WC.Market end, Trade=function() return WC.Trade end},
            BookFormat={money=tostring},
            BookStore={dirty=function(kind) assert(kind=="list"); dirty=true end}
        }
        function LIST_DIRTY() return dirty end
        function CLEAR_DIRTY() dirty = false end
    """)
    load_addon_files(lua, ("Harvest_Checklist/BookMarket.lua",))
    lua.execute("MK=HarvestChecklist.BookMarket")
    lua.execute("""
        local house, pending = "Horde", {}
        WC.Market={Open=function() return house end, Home=function() return "Horde" end}
        WC.Trade={LookItem=function(id, done) pending[#pending+1]=done end}
        local a={kind="thing",key="item:1"}
        local b={kind="thing",key="item:2"}
        CLEAR_DIRTY(); MK.priceVisit(a); MK.priceVisit(a); MK.priceVisit(a,true)
        assert(MK.visit.wait and #pending==1 and LIST_DIRTY())
        MK.priceVisit(b)
        pending[1]({house=house,id=1,at=10,rows={{each=100}}})
        assert(MK.visit.wait and MK.visit.id==2)
        CLEAR_DIRTY()
        pending[2](nil,"timeout"); assert(not MK.visit.wait and LIST_DIRTY() and MK.quoteWords(MK.visit)=="No current quote")
        MK.priceVisit(b,true); assert(#pending==3)
        pending[3]({house=house,id=2,at=11,full=true,total=0,rows={}})
        assert(MK.quoteWords(MK.visit)=="None listed")
        MK.priceVisit(b,true)
        pending[4]({id=2,at=12,house=house,rows={{each=30}},total=4})
        assert(not MK.visit.look and MK.quoteWords(MK.visit)=="No current quote")
        MK.priceVisit(b,true)
        local look={id=2,at=12,house=house,full=true,rows={{each=30}},total=4}
        pending[5](look); assert(MK.visit.look==look)
        local reads={{t=9,low=20,gone=2}}
        WC.ChartQuote(reads,look,"Neutral",2); WC.ChartQuote(reads,look,house,1); assert(#reads==1)
        WC.ChartQuote(reads,look,house,2); WC.ChartQuote(reads,look,house,2)
        assert(#reads==2 and reads[2].t==12 and reads[2].low==30 and reads[2].live and not reads[2].gone)
        house=nil; MK.priceVisit(b); assert(not MK.visit and #pending==5)
        house="Neutral"; MK.priceVisit(b);pending[6](look);assert(not MK.visit.look)
        house=nil; local top={kind="chart",item=2,house=MK.chartHouse()}
        MK.priceVisit(top);assert(top.house=="Horde")
        house="Neutral";MK.priceVisit(top);assert(not MK.visit and #pending==6)
        top.house=house;MK.priceVisit(top);assert(MK.visit.wait and #pending==7)
    """)
    layout = lua.eval("WC.ChartLayout")
    problems = []
    # an axis label is a number and one of the game's own coin letters, never a made-up unit ("12kg"
    # read as kilograms): tenths of gold under a hundred gold, whole gold grouped by thousands from it
    label = lua.eval("""(function()
        local c = WC.Chart(UIParent)
        c:SetSize(300, 120)
        local plot = c:GetChildren()
        plot:SetSize(246, 84)
        local tag
        for _, r in ipairs({c:GetRegions()}) do
            if r.font == WC.Style.FONT.caps then tag = r break end
        end
        assert(tag, "chart price tag FontString not found")
        return function(price)
            c:Plot({}, price, nil, 3600, 1000)
            return tag:GetText()
        end
    end)()""")
    import re
    for c, want in [(1, "1c"), (99, "99c"), (100, "1s"), (9999, "99s"), (10000, "1.0g"), (953000, "95.3g"), (999499, "99.9g"),
                    (999500, "100g"), (1317000, "132g"), (123400000, "12,340g"), (2147483647, "214,748g")]:
        if label(c) != want:
            problems.append("the axis says %r for %d copper, not %r" % (label(c), c, want))
    for c in [rnd.randint(1, 10 ** rnd.randint(1, 9)) for _ in range(2000)]:
        if not re.fullmatch(r"\d{1,3}(,\d{3})*g|\d{1,2}\.\dg|\d{1,2}s|\d{1,2}c", label(c)):
            problems.append("the axis says %r for %d copper" % (label(c), c))
    for run in range(runs):
        n = rnd.randint(0, 40)
        t, reads = 1000, []
        for _ in range(n):
            t += rnd.choice([600, 3600, 3600 * 5, 86400 * 3])
            low = None if rnd.random() < 0.2 else rnd.randint(1, 50000)
            reads.append({"t": t, "low": low, "gone": rnd.choice([0, 0, rnd.randint(1, 90)])})
        frm = rnd.randint(0, t + 1)
        to = frm + rnd.randint(1, 86400 * 30)
        line = rnd.choice([None, rnd.randint(1, 60000)])
        w, h, strip = rnd.randint(40, 500), rnd.randint(30, 300), rnd.choice([0, 18])
        lt = lua.table_from([lua.table_from(r) for r in reads])
        out = layout(lt, frm, to, line, w, h, strip)
        where = "run %d" % run
        inside = [r for r in reads if frm <= r["t"] <= to]
        priced = [r for r in inside if r["low"] is not None]
        dots = list(out.dots.values())
        if len(dots) != len(priced):
            problems.append("%s: %d priced reads in range, %d dots" % (where, len(priced), len(dots)))
            continue
        if not priced and line is None:
            if out.lo is not None:
                problems.append("%s: a scale with nothing to show" % where)
            continue
        lo, hi = out.lo, out.hi
        if lo is None or hi <= lo:
            problems.append("%s: no scale (%s, %s)" % (where, lo, hi))
            continue
        for r, d in zip(priced, dots):
            if d.t != r["t"]:
                problems.append("%s: dot at %s for the read at %s" % (where, d.t, r["t"]))
            ex = (r["t"] - frm) / (to - frm) * w
            ey = strip + (r["low"] - lo) / (hi - lo) * (h - strip)
            if abs(d.x - ex) > 1e-6 or abs(d.y - ey) > 1e-6:
                problems.append("%s: the read at %s drawn at %.2f,%.2f, it stands at %.2f,%.2f" % (where, r["t"], d.x, d.y, ex, ey))
            if not (-1e-9 <= d.x <= w + 1e-9 and strip - 1e-9 <= d.y <= h + 1e-9):
                problems.append("%s: a dot outside the plot (%.1f, %.1f)" % (where, d.x, d.y))
            if not (lo <= r["low"] <= hi):
                problems.append("%s: a price %d outside the scale %s..%s" % (where, r["low"], lo, hi))
        if line is not None and not (lo <= line <= hi):
            problems.append("%s: the line %d outside the scale" % (where, line))
        bars = list(out.bars.values())
        gone = [r for r in inside if r["gone"] > 0]
        if strip == 0 and bars:
            problems.append("%s: bars with no strip" % where)
        if strip > 0 and len(bars) != len(gone):
            problems.append("%s: %d reads in range saw units leave, %d bars" % (where, len(gone), len(bars)))
        for b in bars:
            if not (0 < b.h <= strip):
                problems.append("%s: a bar %.1f high in a strip of %d" % (where, b.h, strip))
    for p in problems[:40]:
        print("FAIL", p)
    print("%d runs, seed %d: %s" % (runs, seed, "%d problems" % len(problems) if problems else "ok"))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
