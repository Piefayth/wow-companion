"""The window's chart part's drawing, held (python -I tools/test_chart.py [runs] [seed]; needs lupa):
WC.ChartLayout (addon/WowCompanion/Chart.lua) on random reads. Every read inside the range that
found a price is one dot, inside the plot, at its time and price; a read that found none is no dot
(a gap, never a line: nothing joins two dots); no read outside the range is drawn; the price line
and every dot sit between the scale's ends; the bars of what left stay in the strip under the
prices, the tallest the most that left at a read in range.
"""
import os
import random
import sys

from lupa import lua51
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 300
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(1 << 30)
    rnd = random.Random(seed)
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute("WC = { Style = {} }")
    src = open(os.path.join(ROOT, "addon", "WowCompanion", "Chart.lua"), encoding="utf-8").read()
    lua.execute(src)
    layout = lua.eval("WC.ChartLayout")
    problems = []
    # an axis label never outgrows the room left of the plot: five characters at most, at any price
    # ("131.7g" ran out past the chart's frame), the edges of each form among them
    label = lua.eval("WC.ChartLabel")
    for c in [1, 99, 100, 9999, 10000, 99949, 999499, 999500, 1000000, 1317000, 99994999, 99995000, 99999999, 2147483647] + [rnd.randint(1, 10 ** rnd.randint(1, 9)) for _ in range(2000)]:
        said = label(c)
        if len(said) > 5:
            problems.append("the axis says %r for %d copper: %d characters" % (said, c, len(said)))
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
