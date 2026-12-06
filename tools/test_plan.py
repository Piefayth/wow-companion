"""The planner, addon/WowCompanion_Travel/Plan.lua, under Lua 5.1 (python -I tools/test_plan.py; needs lupa).

Walking here is the test's own (WALK yd/s on a straight line, on one continent): the planner is held to
the graph it is given, never to how long walking takes, which is the walking maps' step search's.
  1. no walking (T.Walk nil): no way, though flights would join the two places
  2. over walking and flights only, 200 random pairs of places on the two continents and random known
     nodes: the planner's seconds are Floyd-Warshall's over the same graph, every leg ends later than the
     one before, the last at the goal, each flight's hops WC.Travel.FlightsFrom's
  3. the step slices: a search stopped after every place settled gives the way a search run whole does
  4. a boat's timetable: reaching its stop just before it leaves, the ride's end is its arrival; just
     after, a whole period later; with no timetable it is no way
  5. jumps: one faster than any other way is taken, first; one slower is not
  6. a goal inside an instance: the way ends at its entrance, then "enter"; a start inside one begins
     with "enter" at its entrance; both in the same instance: one walk
"""
import math
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import luagame  # noqa: E402  (contained)

NAV = os.path.join(HERE, "..", "addon", "WowCompanion_Travel")
WALK = 7.0
FAILS = []


def check(what, ok):
    if not ok:
        FAILS.append(what)


def main():
    lua = luagame.runtime()
    lua.execute("WC = {}")
    for f in ("TravelData.lua", "Travel.lua", "Plan.lua"):
        lua.execute(open(os.path.join(NAV, f), encoding="utf-8").read())
    T = lua.eval("WC.Travel")
    D = T.Data
    lua.execute("""
        WALK = %r
        function walkFn(from, places)
            local out = {}
            for i, p in ipairs(places) do
                if p.c == from.c then out[i] = math.sqrt((p.x - from.x) ^ 2 + (p.y - from.y) ^ 2) / WALK end
            end
            return out
        end
        function run(job, every)
            local n = 0
            while not job.Step(function() n = n + 1 return not every or n %% every ~= 0 end) do end
            return job.legs
        end
        function place(c, x, y) return { c = c, x = x, y = y } end
    """ % WALK)
    run, place = lua.eval("run"), lua.eval("place")
    nodes = {int(n): (int(e.c), float(e.x), float(e.y)) for n, e in D.nodes.items()}

    def legs_of(t):
        return [t[i] for i in range(1, len(t) + 1)] if t else None

    def plan(a, b, known, jumps=None, every=None, now=0):
        knows = lua.eval("function(set) return function(n) return set[n] == true end end")(lua.table_from({n: True for n in known}))
        return legs_of(run(T.Plan(a, b, now, knows, jumps), every))

    # 1
    T.Walk = None
    a, b = nodes[23], nodes[22]
    check("1 a way with no walking", plan(place(*a), place(*b), {22, 23}) is None)
    lua.execute("WC.Travel.Walk = walkFn")

    # 2, 3
    rng = random.Random(5)
    for k in range(200):
        c = rng.choice((0, 1))
        on = [n for n, v in nodes.items() if v[0] == c]
        known = set(rng.sample(on, rng.randint(0, len(on))))
        xs, ys = [nodes[n][1] for n in on], [nodes[n][2] for n in on]
        a = (c, rng.uniform(min(xs), max(xs)), rng.uniform(min(ys), max(ys)))
        b = (c, rng.uniform(min(xs), max(xs)), rng.uniform(min(ys), max(ys)))
        pts = [a, b] + [nodes[n] for n in sorted(known)]
        names = [None, None] + sorted(known)
        m = len(pts)
        d = [[math.dist(p[1:], q[1:]) / WALK for q in pts] for p in pts]
        knowsT = lua.eval("function(set) return function(n) return set[n] == true end end")(lua.table_from({n: True for n in known}))
        for i in range(2, m):
            fl = T.FlightsFrom(names[i], knowsT)
            for j in range(2, m):
                f = fl[names[j]]
                if f and f.seconds:
                    d[i][j] = min(d[i][j], float(f.seconds))
        for x in range(m):
            for i in range(m):
                for j in range(m):
                    if d[i][x] + d[x][j] < d[i][j]:
                        d[i][j] = d[i][x] + d[x][j]
        legs = plan(place(*a), place(*b), known)
        if not legs:
            check("2 no way from %s to %s" % (a, b), False)
            continue
        ends = [float(l.at) for l in legs]
        check("2 %s to %s: %.2f s, Floyd-Warshall's %.2f" % (a, b, ends[-1], d[0][1]), abs(ends[-1] - d[0][1]) < 1e-6)
        check("2 legs not later each", all(x <= y for x, y in zip(ends, ends[1:])))
        last = legs[-1].to
        check("2 the last leg not at the goal", (float(last.x), float(last.y)) == (b[1], b[2]))
        for i, l in enumerate(legs):
            if l.kind == "flight":
                start = legs[i - 1].to.node if i else None
                f = T.FlightsFrom(start, knowsT)[l.node]
                check("2 a flight's hops not FlightsFrom's", f and list(f.hops.values()) == list(l.hops.values()))
        if k % 10 == 0:
            sliced = plan(place(*a), place(*b), known, every=2)
            check("3 sliced %s, whole %s" % (sliced and float(sliced[-1].at), ends[-1]),
                  sliced and [float(l.at) for l in sliced] == ends)

    # 4: a boat with a test timetable (the data's ones are unmeasured)
    tid = next(int(i) for i, tr in D.transports.items() if len(tr.stops) == 2 and tr.stops[1].c == tr.stops[2].c)
    tr = D.transports[tid]
    s1, s2 = tr.stops[1], tr.stops[2]
    a, b = (int(s1.c), float(s1.x), float(s1.y)), (int(s2.c), float(s2.x), float(s2.y))
    walk_only = math.dist(a[1:], b[1:]) / WALK
    legs = plan(place(*a), place(*b), set())
    check("4 a boat with no timetable is a way: %s" % [(l.kind, float(l.at)) for l in legs],
          [l.kind for l in legs] == ["walk"] and abs(float(legs[0].at) - walk_only) < 1e-6)
    period, ride = 300.0, 60.0
    lua.execute("WC.Travel.Data.transports[%d].times = { period = %r, phase = 1000, leave = { 0, %r } }"
                % (tid, period, ride + float(s2.wait)))
    just = plan(place(*a), place(*b), set(), now=1000 + period - 1)
    check("4 just before it leaves: %s" % [(l.kind, float(l.at)) for l in just], "ride" in [l.kind for l in just] and abs(float(just[-1].at) - (1 + ride)) < 1e-6)
    late = plan(place(*a), place(*b), set(), now=1000 + 1)
    want = min(walk_only, period - 1 + ride)
    check("4 just after it left: %s, want %.1f" % (float(late[-1].at), want), abs(float(late[-1].at) - want) < 1e-6)
    lua.execute("WC.Travel.Data.transports[%d].times = nil" % tid)

    # 5
    a, b = nodes[23], nodes[22]
    far = (1, b[1] + 5, b[2] + 5)
    fast = lua.table_from([lua.table_from({"to": place(*far), "seconds": 3})])
    legs = plan(place(*a), place(*b), set(), jumps=fast)
    check("5 a fast jump not taken first: %s" % [l.kind for l in legs], legs[0].kind == "jump" and int(legs[0].jump) == 1)
    slow = lua.table_from([lua.table_from({"to": place(*far), "seconds": 1e7})])
    check("5 a slow jump taken", all(l.kind != "jump" for l in plan(place(*a), place(*b), set(), jumps=slow)))

    # 6
    mid, e = next((int(m), e) for m, e in D.entrances.items())
    outside = (int(e.c), float(e.x) + 300, float(e.y))
    inside = place(mid, 10, 10)
    legs = plan(place(*outside), inside, set())
    check("6 into an instance: %s" % [l.kind for l in legs], [l.kind for l in legs] == ["walk", "enter"]
          and (float(legs[0].to.x), float(legs[0].to.y)) == (float(e.x), float(e.y)) and abs(float(legs[0].at) - 300 / WALK) < 1e-6)
    legs = plan(inside, place(*outside), set())
    check("6 out of an instance: %s" % [l.kind for l in legs], [l.kind for l in legs] == ["enter", "walk"])
    legs = plan(inside, place(mid, 10, 80), set())
    check("6 inside one instance: %s" % [l.kind for l in legs], [l.kind for l in legs] == ["walk"] and abs(float(legs[0].at) - 10) < 1e-6)

    for f in FAILS[:20]:
        print("FAIL", f)
    if FAILS:
        sys.exit("plan: %d failed" % len(FAILS))
    print("plan: ok (200 random ways equal to Floyd-Warshall's, slices, a boat's wait, jumps, instances)")


if __name__ == "__main__":
    main()
