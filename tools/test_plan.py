"""The planner, addon/WowCompanion_Travel/Plan.lua, under Lua 5.1 (python -I tools/guard.py tools/test_plan.py; needs lupa).

Walking here is the test's own (a job: WALK yd/s on a straight line, on one continent, or in 2 that times a
detour of its own, never shorter): the planner is held to the graph it is given, never to how long walking
takes, which is the walking maps' (tools/test_walk.py).
  1. no walk: no way, though flights would join the two places
  2. over walking, flights and lifts only, 200 random pairs of places on the two continents and random known
     nodes, each walk a detour (so a walk on from a place walked to is often the faster, which the planner
     never offers): the planner's seconds are Dijkstra's over the same graph with no walk from a place come
     to on foot, every leg ends later than the one before, the last at the goal, each flight's hops
     WC.Travel.FlightsFrom's, its walks each a path from where it starts to where it ends, each walk resumed
     after giving its slice up; and it walks fewer walks than it is offered
  3. the step slices: a search stopped after every place settled gives the way a search run whole does; a
     plan to the same goal from another place, given the first's kept walks, gives the way a plan with none
     kept does and walks again no walk between two places that are not its start (one left part done by
     a plan let go goes on where it stopped)
  4. a loop of three stops on one continent (303) with a test timetable: from every stop to every other, at
     times before its phase and through its wrap, the way's end is the first arrival after the first
     departure counted out (or walking, when faster); an unverified service supplies no ride
  5. deterministic tie-breaking: two equally fast routes through different flight nodes pick the lower node ID
     regardless of table hash order
  6. a goal inside an instance: the way ends at its entrance, then "enter"; both in the same instance: one
     walk
"""
import heapq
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
        DETOUR, NOWAY, walked = false, false, 0
        function detour(a, b) return 1 + math.abs(math.sin(a.x * 12.9898 + a.y * 78.233 + b.x * 3.17 + b.y * 0.71)) end
        WALKS = {}
        function walkFn(from, to, speeds)
            walked = walked + 1
            WALKS[#WALKS + 1] = from.x .. "," .. from.y .. ">" .. to.x .. "," .. to.y
            local job = { calls = 0 }
            function job.Step()
                -- a walk takes two steps, the first giving the slice up, so the planner resumes it
                job.calls = job.calls + 1
                if job.calls == 1 then return false end
                if not NOWAY and to.c == from.c then
                    job.seconds = math.sqrt((to.x - from.x) ^ 2 + (to.y - from.y) ^ 2) / speeds.run * (DETOUR and detour(from, to) or 1)
                    job.path = { { x = from.x, y = from.y }, { x = to.x, y = to.y } }
                end
                return true
            end
            return job
        end
        WC.Travel.Approach = function(p) return function() return true,p[2] end end
        WC.Travel.Walk = walkFn
        function run(job, every)
            local n = 0
            while not job.Step(function() n = n + 1 return not every or n %% every ~= 0 end) do end
            return job.legs
        end
        function place(c, x, y) return { c = c, x = x, y = y } end
    """ % WALK)
    run, place = lua.eval("run"), lua.eval("place")
    nodes = {int(n): (int(e.c), float(e.x), float(e.y)) for n, e in D.nodes.items()}
    ground_links = []
    for links in (D.liftLinks, D.passages):
        for link in links.values():
            if link.side and str(link.side) != "test":
                continue
            stops = [(int(s.c), float(s.x), float(s.y)) for s in link.stops.values()]
            sec = float(link.seconds) if link.seconds else math.dist(stops[0][1:], stops[1][1:]) / WALK
            ground_links.append((sec, stops))

    def legs_of(t):
        return [t[i] for i in range(1, len(t) + 1)] if t else None

    def plan(a, b, known, every=None, now=0, kept=None):
        knows = lua.eval("function(set) return function(n) return set[n] == true end end")(lua.table_from({n: True for n in known}))
        return legs_of(run(T.Plan(a, b, now, knows, lua.table(run=WALK, swim=WALK), kept, "test"), every))

    def detour(a, b):
        return 1 + abs(math.sin(a[1] * 12.9898 + a[2] * 78.233 + b[1] * 3.17 + b[2] * 0.71))

    # 1
    lua.execute("NOWAY = true")
    a, b = nodes[23], nodes[22]
    check("1 a way with no walk", plan(place(*a), place(*b), {22, 23}) is None)
    lua.execute("NOWAY, DETOUR = false, true")
    g = lua.globals()
    offered = walked = 0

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
        ground_edges = []
        for sec, stops in ground_links:
            if all(s[0] == c for s in stops):
                base = len(pts)
                pts.extend(stops)
                names.extend([None] * len(stops))
                for u in range(len(stops)):
                    for v in range(len(stops)):
                        if u != v:
                            ground_edges.append((base + u, base + v, sec))
        m = len(pts)
        walk = [[math.dist(p[1:], q[1:]) / WALK * detour(p, q) if p != q else 0.0 for q in pts] for p in pts]
        fly = [[None] * m for _ in range(m)]
        ground = [[None] * m for _ in range(m)]
        knowsT = lua.eval("function(set) return function(n) return set[n] == true end end")(lua.table_from({n: True for n in known}))
        for i in range(2, m):
            if names[i] is None:
                continue
            fl = T.FlightsFrom(names[i], knowsT)
            for j in range(2, m):
                if names[j] is None:
                    continue
                f = fl[names[j]]
                if f and f.seconds:
                    fly[i][j] = float(f.seconds)
        for u, v, sec in ground_edges:
            if ground[u][v] is None or sec < ground[u][v]:
                ground[u][v] = sec
        # Dijkstra's over (place, last kind): no walk after walk, and no flight after flight
        # (a chained flight is one continuous flight in FlightsFrom, never two tickets).
        best = {(0, "start"): 0.0}
        heap = [(0.0, 0, "start")]
        while heap:
            t, i, prev_kind = heapq.heappop(heap)
            if t > best[(i, prev_kind)]:
                continue
            for j in range(m):
                if j == i:
                    continue
                edges = (
                    ((j, "walk"), None if prev_kind == "walk" else walk[i][j]),
                    ((j, "flight"), None if prev_kind == "flight" else fly[i][j]),
                    ((j, "ground"), ground[i][j]),
                )
                for to, cost in edges:
                    if cost is not None and t + cost < best.get(to, math.inf):
                        best[to] = t + cost
                        heapq.heappush(heap, (t + cost, to[0], to[1]))
        fastest = min(best.get((1, kind), math.inf) for kind in ("walk", "flight", "ground"))
        before = g.walked
        legs = plan(place(*a), place(*b), known)
        walked += g.walked - before
        offered += m * (m - 1)
        if not legs:
            check("2 no way from %s to %s" % (a, b), False)
            continue
        ends = [float(l.at) for l in legs]
        check("2 %s to %s: %.2f s, Dijkstra's %.2f" % (a, b, ends[-1], fastest), abs(ends[-1] - fastest) < 1e-6)
        check("2 legs not later each", all(x <= y for x, y in zip(ends, ends[1:])))
        last = legs[-1].to
        check("2 the last leg not at the goal", (float(last.x), float(last.y)) == (b[1], b[2]))
        for i, l in enumerate(legs):
            if l.kind == "walk":
                p = [(float(q.x), float(q.y)) for q in l.path.values()]
                start = (float(legs[i - 1].to.x), float(legs[i - 1].to.y)) if i else (a[1], a[2])
                check("2 a walk's path not from its start to its end", p[0] == start and p[-1] == (float(l.to.x), float(l.to.y)))
            if l.kind == "flight":
                check("2 consecutive flight legs", i == 0 or legs[i - 1].kind != "flight")
                start = legs[i - 1].to.node if i else None
                f = T.FlightsFrom(start, knowsT)[l.node]
                check("2 a flight's hops not FlightsFrom's", f and list(f.hops.values()) == list(l.hops.values()))
        if k % 10 == 0:
            sliced = plan(place(*a), place(*b), known, every=2)
            check("3 sliced %s, whole %s" % (sliced and float(sliced[-1].at), ends[-1]),
                  sliced and [float(l.at) for l in sliced] == ends)
            # kept walks: a plan from a let go part done, then from a, then from a2, all to b
            kept = lua.table()
            a2 = (c, rng.uniform(min(xs), max(xs)), rng.uniform(min(ys), max(ys)))
            knowsK = lua.eval("function(set) return function(n) return set[n] == true end end")(lua.table_from({n: True for n in known}))
            part = T.Plan(place(*a), place(*b), 0, knowsK, lua.table(run=WALK, swim=WALK), kept)
            lua.eval("function(job) local n = 0 job.Step(function() n = n + 1 return n < 40 end) end")(part)
            g.WALKS = lua.table()
            kept1 = plan(place(*a), place(*b), known, kept=kept)
            first = set(g.WALKS.values())
            g.WALKS = lua.table()
            kept2 = plan(place(*a2), place(*b), known, kept=kept)
            again = [w for w in g.WALKS.values() if not w.startswith("%s,%s>" % (a2[1], a2[2])) and w in first]
            fresh = plan(place(*a2), place(*b), known)
            check("3 kept walks from the first start: %s, none kept %s" % (kept1 and float(kept1[-1].at), ends[-1]),
                  kept1 and [float(l.at) for l in kept1] == ends)
            check("3 kept walks from a second start: %s, none kept %s" % (kept2 and float(kept2[-1].at), fresh and float(fresh[-1].at)),
                  (kept2 and [float(l.at) for l in kept2]) == (fresh and [float(l.at) for l in fresh]))
            check("3 kept walks walked again: %s" % again, not again)

    check("2 walks every walk offered: %d of %d" % (walked, offered), walked < offered / 2)
    lua.execute("DETOUR = false")

    # 4: a loop on one continent with a test timetable (the data's ones are unmeasured): every stop to every
    # other, at times before its phase and through its wrap, against its departures and arrivals counted out
    tid = 303
    tr = D.transports[tid]
    tr.side, tr.docks = "test", tr.stops
    stops = [tr.stops[k] for k in range(1, len(tr.stops) + 1)]
    check("4 transport 303 is no loop of three stops on one continent", len(stops) == 3 and len({int(x.c) for x in stops}) == 1)
    pts = [(int(x.c), float(x.x), float(x.y)) for x in stops]
    legs = plan(place(*pts[0]), place(*pts[1]), set())
    check("4 a loop with no timetable is a way: %s" % [l.kind for l in legs], [l.kind for l in legs] == ["walk"])
    # a timetable as the boat keeps it: 40 s to stop 2, its wait, 40 s to stop 3, which is stop 1's dock (the
    # loop's end is its start, each with its own wait): stop 3 left as stop 1 is come to
    period, phase = 200.0, 1000.0
    waits = [float(x.wait) for x in stops]
    leave = [0.0, 40 + waits[1], 0.0]
    leave[2] = period - waits[0]
    check("4 the timetable is not the boat's: %s" % leave, leave[2] - waits[2] == leave[1] + 40)
    lua.execute("WC.Travel.Data.transports[%d].times = { period = %r, phase = %r, leave = { %r, %r, %r } }"
                % ((tid, period, phase) + tuple(leave)))
    for now in (900.0, 999.5, 1000.0, 1061.3, 1119.9, 1250.0, 1371.0):
        for i in range(3):
            for j in range(3):
                if pts[i] == pts[j]:
                    continue
                # boarded at any stop at i's dock, left at any at j's: the first arrival after the departure
                at_i = [k for k in range(3) if pts[k] == pts[i]]
                at_j = [k for k in range(3) if pts[k] == pts[j]]
                end = min(min(phase + leave[m] - waits[m] + k * period for k in range(-20, 20) for m in at_j
                              if phase + leave[m] - waits[m] + k * period > go)
                          for go in (min(phase + leave[q] + k * period for k in range(-20, 20) if phase + leave[q] + k * period >= now)
                                     for q in at_i))
                want = min(end - now, math.dist(pts[i][1:], pts[j][1:]) / WALK)
                legs = plan(place(*pts[i]), place(*pts[j]), set(), now=now)
                got = float(legs[-1].at)
                check("4 stop %d to %d at %s: %.2f s, counted %.2f" % (i + 1, j + 1, now, got, want), abs(got - want) < 1e-6)
                if end - now < want + 1e-6:
                    check("4 stop %d to %d at %s: no ride" % (i + 1, j + 1, now), "ride" in [l.kind for l in legs])
    lua.execute("WC.Travel.Data.transports[%d].times = nil" % tid)

    # 5: deterministic tie-breaking across equal-time routes regardless of table key order
    lua.execute("""
        local savedNodes, savedFlights = WC.Travel.Data.nodes, WC.Travel.Data.flights
        local picks = {}
        for _, order in ipairs({ { 10, 20, 30, 40 }, { 40, 30, 20, 10 } }) do
            local nd = {}
            -- force different hash layouts with distinct dummy keys
            for k = 1, (order[1] == 10 and 1 or 50) do nd[1000 + k] = { c = 9, x = 0, y = 0, side = "B", name = "d" } end
            for _, id in ipairs(order) do
                if id == 10 then nd[id] = { c = 5, x = 0, y = 0, side = "B", name = "A" }
                elseif id == 20 then nd[id] = { c = 5, x = 100, y = 100, side = "B", name = "B1" }
                elseif id == 30 then nd[id] = { c = 5, x = 100, y = -100, side = "B", name = "B2" }
                else nd[id] = { c = 5, x = 200, y = 0, side = "B", name = "C" } end
            end
            WC.Travel.Data.nodes = nd
            WC.Travel.Data.flights = {
                [10] = { [20] = { seconds = 5, yards = 100 }, [30] = { seconds = 5, yards = 100 } },
                [20] = { [40] = { seconds = 5, yards = 100 } },
                [30] = { [40] = { seconds = 5, yards = 100 } },
            }
            local job = WC.Travel.Plan(place(5, 0, 0), place(5, 200, 0), 0, function(n) return n <= 40 end, { run = WALK, swim = WALK })
            local legs = run(job)
            picks[#picks + 1] = legs and legs[2] and legs[2].hops and legs[2].hops[1] or -1
        end
        WC.Travel.Data.nodes, WC.Travel.Data.flights = savedNodes, savedFlights
        TIE_PICKS = picks
    """)
    picks = list(g.TIE_PICKS.values())
    check("5 deterministic tie-breaking: %s" % picks, picks == [20, 20])

    # 6
    mid, e = next((int(m), e) for m, e in D.entrances.items())
    outside = (int(e.c), float(e.x) + 300, float(e.y))
    inside = place(mid, 10, 10)
    legs = plan(place(*outside), inside, set())
    check("6 into an instance: %s" % [l.kind for l in legs], [l.kind for l in legs] == ["walk", "enter"]
          and (float(legs[0].to.x), float(legs[0].to.y)) == (float(e.x), float(e.y)) and abs(float(legs[0].at) - 300 / WALK) < 1e-6)
    legs = plan(inside, place(mid, 10, 80), set())
    check("6 inside one instance: %s" % [l.kind for l in legs], [l.kind for l in legs] == ["walk"] and abs(float(legs[0].at) - 10) < 1e-6)

    # 7: changing speed evicts the superseded speed bucket instead of accumulating unbounded walk caches
    evicted = lua.eval("""function()
        local T = WC.Travel
        local kept = {}
        local a, b = { c = 1, x = 0, y = 0 }, { c = 1, x = 100, y = 0 }
        local j1 = T.Plan(a, b, 0, function() return false end, { run = 7, swim = 4.72 }, kept, "test")
        while not j1.Step(function() return true end) do end
        local w1 = kept.walks
        local j2 = T.Plan(a, b, 0, function() return false end, { run = 11.2, swim = 4.72 }, kept, "test")
        while not j2.Step(function() return true end) do end
        local w2 = kept.walks
        local n = 0
        for k in pairs(kept) do if k ~= "all" and k ~= "measured" and k ~= "speed" and k ~= "walks" then n = n + 1 end end
        return w1 ~= nil and w2 ~= nil and w1 ~= w2 and n == 0
    end""")()
    check("7 speed change evicts superseded walk cache bucket", bool(evicted))
    lua.execute("""
        local T=WC.Travel
        for _,sample in ipairs({
            {536,55,23,44,53},{726,69,48,25,30,40},{700,69,48,25,42},
            {612,69,48,25,55},{465,80,25,44,53},
        }) do
            local elapsed,from=table.remove(sample,1),table.remove(sample,1)
            assert(T.FlightSeconds(from,sample)==elapsed)
        end
        DETOUR,NOWAY=false,false
        local a=place(1,20,0)
        local b,c=place(1,21,0),place(1,19,0)
        b.z,c.z=1,1
        local function pick(x,y)
            return run(T.Plan(a,{c=1,surfaces={x,y}},0,nil,{run=7,swim=4.72},{},"test"),7)
        end
        assert(pick(b,c).surface==pick(c,b).surface)
        T.Walk=function(from,to,speeds)
            local w=walkFn(from,to,speeds)
            w.drops=to.x==21 and 1 or 0
            return w
        end
        c.x=32
        assert(pick(b,c).surface==c and pick(c,b).surface==c)
        assert(pick(b,b).drops==1)
    """)

    for f in FAILS[:20]:
        print("FAIL", f)
    if FAILS:
        sys.exit("plan: %d failed" % len(FAILS))
    print("plan: ok (200 random ways equal to Dijkstra's, %d walks walked of %d offered; slices, a loop's waits, instances)" % (walked, offered))


if __name__ == "__main__":
    main()
