"""Our travel facts and flight rules against what players recorded (python -I tools/guard.py tools/test_travel.py; needs lupa).

  1. addon/WowCompanion_Travel/TravelData.lua is what tools/nav/travel.py makes now (never stale, never edited
     by hand), and loads under Lua 5.1 with Travel.lua; sides by anchors (Stormwind 2 Alliance's,
     Orgrimmar 23 Horde's); no node no flight names, no flight from a node to itself
  2. EG Link's players' timed direct flights: every one within travel.DIRECT of its track's yards at the
     data's speed but the ones Travel.lua's header names (FASTER: flown off their tracks), whose players'
     seconds, and only theirs, the data keeps
  3. their timed flights through nodes, against WC.Travel.FlightSeconds of their hops: none recorded
     longer than ours by more than travel.DIRECT (a timing begun late is shorter, one ended late never
     happened); of the joinings at a node (dropping 0, 1 or 2 points each side), the data's (1) is the
     nearest their times on the median, over the flights within LATE of it and of no leg off its track
  4. every route they flew through nodes is WC.Travel.Flight's shortest over some set of nodes they knew
     (the nodes our route takes that theirs does not, left out until it is theirs), but the ones flown
     from Thunder Bluff to the Crossroads through Camp Taurajo (DETOUR, Travel.lua's header): those, and
     no others; printed: how many are ours with their whole side known
  5. every transport's loop stops at two places or more with waits, on its legs' continents, and no leg
     jumps (a step longer than the loop's own longest between stops at a continent's ordinary spacing,
     JUMP), and its stops sail what its legs do (each stop's nextYards the legs' to the next: the loop's
     wrap from its last point to its first sails nothing); every lift a period and a rise; every entrance on
     a continent
"""
import math
import re
import os
import statistics
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "nav"))
import luagame  # noqa: E402  (contained)
import gamedata  # noqa: E402
import travel  # noqa: E402

NAV = os.path.join(os.path.dirname(HERE), "addon", "WowCompanion_Travel")
LATE = 5.0      # seconds: a multi-hop time recorded shorter than ours by more is a timing begun late
JUMP = 2000.0   # yards: no transport's course steps farther between two points of one leg (the client's
                # spacing is under 2,000; the moves it marks TELEPORT are 4,500 and 13,685)
FASTER = {(10, 13), (13, 10), (11, 21), (53, 3242), (3242, 53)}  # flown off their client tracks
DETOUR = (22, 77, 25)  # Thunder Bluff through Camp Taurajo to the Crossroads

problems = []


def check(what, ok):
    if not ok:
        problems.append(what)


def tracks():
    """Every path's whole points, from the client's tables: {(from, to): [(x, y, z), ...]}."""
    pts, ends = {}, {}
    for r in gamedata.table("TaxiPath"):
        ends[r["ID"]] = (int(r["FromTaxiNode"]), int(r["ToTaxiNode"]))
    for r in gamedata.table("TaxiPathNode"):
        pts.setdefault(r["PathID"], []).append((int(r["NodeIndex"]), (float(r["Loc_0"]), float(r["Loc_1"]), float(r["Loc_2"]))))
    return {ends[p]: [q for _, q in sorted(v)] for p, v in pts.items() if p in ends}


def joined(paths, k):
    out = []
    for i, p in enumerate(paths):
        out += p[k if i else 0:len(p) - k if i < len(paths) - 1 else len(p)]
    return sum(math.dist(a, b) for a, b in zip(out, out[1:]))


def main():
    written = open(os.path.join(NAV, "TravelData.lua"), encoding="utf-8").read()
    # made from the build it names, whatever this machine's game (none on the release's: wago's newest)
    gamedata.BUILD = re.search(r'^build = "([^"]+)"', written, re.M).group(1)
    data = travel.build()
    made = travel.lua(data)
    if written != made:
        # where they part, so a machine we cannot reach says what differs
        a, b = written.splitlines(), made.splitlines()
        k = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
        print("TravelData line %d: file %r, made %r (%d lines vs %d)" % (k + 1, a[k][:200] if k < len(a) else None, b[k][:200] if k < len(b) else None, len(a), len(b)))
    check("1 TravelData.lua is not what tools/nav/travel.py makes now: run it", written == made)
    check("1 sides: Stormwind %s, Orgrimmar %s" % (data["nodes"][2]["side"], data["nodes"][23]["side"]),
          data["nodes"][2]["side"] == "A" and data["nodes"][23]["side"] == "H")
    named = {a for a in data["flights"]} | {b for tos in data["flights"].values() for b in tos}
    check("1 nodes no flight names", set(data["nodes"]) == named)
    check("1 a flight from a node to itself", all(a not in tos for a, tos in data["flights"].items()))
    lua = luagame.runtime()
    lua.execute("WC = {}")
    lua.execute(written)
    lua.execute(open(os.path.join(NAV, "Travel.lua"), encoding="utf-8").read())
    T = lua.eval("WC.Travel")
    speed = float(T.Data.speed)

    def seconds(hops):
        s, _ = T.FlightSeconds(hops[0], lua.table_from(hops[1:]))
        return s

    rs = travel.routes()
    direct = [(h, t) for h, t, _ in rs if t and len(h) == 2 and h[1] in data["flights"].get(h[0], {})]
    off = {(h[0], h[1]): data["flights"][h[0]][h[1]]["yards"] / speed - t for h, t in direct}
    faster = {k for k, v in off.items() if abs(v) > travel.DIRECT}
    check("2 the legs off their tracks are %s, Travel.lua's header names %s" % (sorted(faster), sorted(FASTER)), faster == FASTER)
    kept = {(a, b) for a, tos in data["flights"].items() for b, f in tos.items() if "seconds" in f}
    check("2 the legs whose players' seconds the data keeps are %s" % sorted(kept), kept == faster)
    worst = max(abs(v) for k, v in off.items() if k not in faster)

    multi = [(h, t, seconds(h)) for h, t, _ in rs if t and len(h) > 2]
    longer = [(h, t, round(ours, 1)) for h, t, ours in multi if t - ours > travel.DIRECT]
    check("3 multi-hop flights recorded longer than ours: %s" % longer, not longer)
    paths = tracks()
    fair = [(h, t) for h, t, ours in multi if ours - t <= LATE and not any((a, b) in faster for a, b in zip(h, h[1:]))]
    medians = {k: statistics.median(joined([paths[(a, b)] for a, b in zip(h, h[1:])], k) / speed - t for h, t in fair)
               for k in (0, 1, 2)}
    check("3 the joining nearest the players' times drops %s points (medians %s), the data's 1" % (
        min(medians, key=lambda k: abs(medians[k])), {k: round(v, 2) for k, v in medians.items()}),
        min(medians, key=lambda k: abs(medians[k])) == 1)
    near = [ours - t for h, t, ours in multi if ours - t <= LATE]

    def side_known(start):
        side = data["nodes"][start]["side"]
        return {n for n, v in data["nodes"].items() if v["side"] == "B" or v["side"] == side or side == "B"}

    def route(start, end, known):
        got = T.Flight(start, end, lambda n: n in known)
        return list(got[1].values()) if got and got[1] else None

    whole = removed = 0
    unexplained = []
    multi_routes = [h for h, _, _ in rs if len(h) > 2]
    for h in multi_routes:
        known = side_known(h[0]) | set(h)
        got = route(h[0], h[-1], known)
        if got == h[1:]:
            whole += 1
            continue
        for _ in range(10):
            if got is None or got == h[1:]:
                break
            known -= set(got) - set(h)
            got = route(h[0], h[-1], known)
        if got == h[1:]:
            removed += 1
        else:
            unexplained.append(h)
    detour = [h for h in unexplained if any(tuple(h[i:i + 3]) == DETOUR for i in range(len(h) - 2))]
    check("4 routes no set of known nodes explains: %s" % [h for h in unexplained if h not in detour], detour == unexplained)
    check("4 no route is flown through Camp Taurajo any more: Travel.lua's finding is stale", detour)

    for pid, t in data["transports"].items():
        conts = {leg["c"] for leg in t["legs"]}
        check("5 transport %d: stops %s" % (pid, t["stops"]), len(t["stops"]) >= 2 and all(s["wait"] > 0 and s["c"] in conts for s in t["stops"]))
        sailed, legs = sum(s["nextYards"] for s in t["stops"]), sum(leg["yards"] for leg in t["legs"])
        check("5 transport %d: its stops sail %.1f yd, its legs %.1f" % (pid, sailed, legs), abs(sailed - legs) <= 0.05 * len(t["stops"]))
        for leg in t["legs"]:
            step = max((math.dist(a, b) for a, b in zip(leg["points"], leg["points"][1:])), default=0)
            check("5 transport %d: a leg steps %.0f yd" % (pid, step), step <= JUMP)
    for tid, l in data["lifts"].items():
        rise = max(f[3] for f in l["frames"]) - min(f[3] for f in l["frames"])
        check("5 lift %d: period %d, rise %.1f" % (tid, l["period"], rise), l["period"] > 0 and rise > 0)
    check("5 entrances on continents", data["entrances"] and all(e["c"] in (0, 1) for e in data["entrances"].values()))

    # 6: M6 N-stop TransportEstimate & 3D LiftSeconds (Deeprun Tram) & 12 active / 1 superseded transport wiring
    est_ms = float(T.TransportEstimate(11167, 1, 2))
    est_ma = float(T.TransportEstimate(11167, 1, 3))
    est_am = float(T.TransportEstimate(11167, 3, 1))
    est_sw = float(T.TransportEstimate(11616, 2, 1))
    check("6 N-stop t11167 estimates ordered: M->S=%.1f, M->A=%.1f, A->M=%.1f, SW->A=%.1f" % (est_ms, est_ma, est_am, est_sw),
          0 < est_ms < est_ma and 0 < est_am < est_ma and 0 < est_sw < est_ma)
    tram_sec = float(T.LiftSeconds(176080, 2))
    check("6 Deeprun Tram LiftSeconds(176080, 2) = %.2f (expected ~94.5s)" % tram_sec, 90.0 <= tram_sec <= 100.0)
    check("6 superseded t295 unwired and t11167 wired", T.Data.transports[295].docks is None and T.Data.transports[11167].docks is not None)
    for tid, tr in T.Data.transports.items():
        if tr.docks:
            check("6 transport %d: a dock a stop (%d, %d)" % (tid, len(tr.docks), len(tr.stops)), len(tr.docks) == len(tr.stops))

    print("travel: %d nodes, %d flights, %d transports, %d lifts, %d entrances; speed %.2f yd/s; EG Link's %d timed direct "
          "flights, %d on their tracks within %.2f s, %d off them; %d multi-hop within %.1f s of ours (median %.2f, %d timed "
          "late), joinings' medians %s; %d multi-hop routes: %d ours with the side known, %d with nodes they did not know, "
          "%d through Camp Taurajo" % (
              len(data["nodes"]), sum(len(v) for v in data["flights"].values()), len(data["transports"]), len(data["lifts"]),
              len(data["entrances"]), speed, len(direct), len(direct) - len(faster), worst, len(faster), len(near), LATE,
              statistics.median(near), len(multi) - len(near), {k: round(v, 2) for k, v in medians.items()},
              len(multi_routes), whole, removed, len(detour)))
    for p in problems:
        print("FAILED:", p)
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
