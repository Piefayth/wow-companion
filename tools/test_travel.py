"""Our travel facts and flight rules against what players recorded (python -I tools/test_travel.py; needs lupa).

  1. addon/WowCompanion_Nav/TravelData.lua is what tools/nav/travel.py makes of the client's tables now
     (never stale, never edited by hand), and loads under Lua 5.1 with Travel.lua
  2. every flight EG Link's players timed direct, against its track's yards at WC.Travel.SPEED: the
     speed their times give is SPEED (to SPEED_TO), and the legs off it by more than DIRECT are the
     ones Travel.lua's header names (the server flies another track), whose players' seconds the data keeps
  3. every flight they timed through nodes, against WC.Travel.FlightSeconds of their hops (the paths
     joined without the nodes' own points): none recorded longer than ours by more than DIRECT (a
     timing begun late is shorter, one ended late never happened), and those within LATE of it
     within JOINED of it on the median
  4. every route they flew through nodes is WC.Travel.Flight's shortest over some set of nodes they
     knew (the nodes our route takes that theirs does not, left out until it is theirs), but the ones
     flown from Thunder Bluff to the Crossroads through Camp Taurajo (the finding in Travel.lua's
     header): those, and no others, are not
  5. every transport's loop has stops with waits, on its legs' continents; every lift a period and a
     rise; every entrance is on a continent
EG Link's routes are read from the Compendium's pack of them (addon/Compendium_EGLink/Data_route1.lua).
"""
import os
import re
import statistics
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "nav"))
import luagame  # noqa: E402  (contained)
import travel  # noqa: E402

ROOT = os.path.dirname(HERE)
NAV = os.path.join(ROOT, "addon", "WowCompanion_Nav")
ROUTES = os.path.join(ROOT, "addon", "Compendium_EGLink", "Data_route1.lua")
DIRECT = 1.5   # seconds: a direct flight's recorded time from ours, at most
SPEED_TO = 0.05  # yards a second
FASTER = {(10, 13), (13, 10), (11, 21), (53, 3242), (3242, 53)}  # flown faster than their client tracks
LATE = 5.0     # seconds: a multi-hop time recorded shorter than ours by more is a timing begun late
JOINED = 1.0   # seconds: the median of the rest from ours, at most
DETOUR = ("22", "77", "25")  # Thunder Bluff through Camp Taurajo to the Crossroads

problems = []


def check(what, ok):
    if not ok:
        problems.append(what)


def routes():
    """EG Link's routes: (hops as node ids, seconds or None, sources)."""
    text = open(ROUTES, encoding="utf-8").read()
    out = []
    for _, body in re.findall(r'd\[(\d+)\]="([^"]*)"', text):
        for part in body.split(";"):
            f = part.split(",")
            if f[3]:
                out.append((f[3].split("-"), int(f[2]) if f[2] else None, int(f[5] or 0)))
    return out


def main():
    data = travel.build()
    written = open(os.path.join(NAV, "TravelData.lua"), encoding="utf-8").read()
    check("1 TravelData.lua is not what tools/nav/travel.py makes now: run it", written == travel.lua(data))
    lua = luagame.runtime()
    lua.execute("WC = {}")
    lua.execute(written)
    lua.execute(open(os.path.join(NAV, "Travel.lua"), encoding="utf-8").read())
    T = lua.eval("WC.Travel")
    flights = sum(len(v) for v in data["flights"].values())
    check("1 the flights read back", sum(1 for a in T.Data.flights.values() for _ in a.values()) == flights)

    def seconds(hops):
        s, _ = T.FlightSeconds(int(hops[0]), lua.table_from([int(h) for h in hops[1:]]))
        return s

    rs = routes()
    speed = float(T.SPEED)
    direct = [(h, t, data["flights"][int(h[0])][int(h[1])]["yards"]) for h, t, _ in rs if t and len(h) == 2]
    check("2 the timed direct flights' speed is %.2f, Travel.lua says %.2f" % (statistics.median(y / t for h, t, y in direct), speed),
          abs(statistics.median(y / t for h, t, y in direct) - speed) <= SPEED_TO)
    off = {(int(h[0]), int(h[1])): y / speed - t for h, t, y in direct}
    faster = {k for k, v in off.items() if abs(v) > DIRECT}
    check("2 the legs off their tracks are %s, Travel.lua's header names %s" % (sorted(faster), sorted(FASTER)), faster == FASTER)
    worst = max((abs(v) for k, v in off.items() if k not in faster), default=0)
    timed = {(a, b) for a, tos in data["flights"].items() for b, f in tos.items() if "seconds" in f}
    check("2 every timed direct flight's seconds are in the data", {(int(h[0]), int(h[1])) for h, t, _ in rs if t and len(h) == 2} <= timed)
    multi = [(h, t, seconds(h)) for h, t, _ in rs if t and len(h) > 2]
    longer = [(h, t, round(ours, 1)) for h, t, ours in multi if t - ours > DIRECT]
    check("3 multi-hop flights recorded longer than ours: %s" % longer, not longer)
    near = [ours - t for h, t, ours in multi if ours - t <= LATE]
    late = len(multi) - len(near)
    check("3 the multi-hop flights' median %.2f s from ours (at most %.1f)" % (statistics.median(near), JOINED),
          abs(statistics.median(near)) <= JOINED)

    def flies(hops):
        side = data["nodes"][int(hops[0])]["side"]
        known = {n for n, v in data["nodes"].items() if v["side"] in ("B", side) or side == "B"} | {int(h) for h in hops}
        want = [int(h) for h in hops[1:]]
        for _ in range(10):
            got = T.Flight(int(hops[0]), int(hops[-1]), lambda n: n in known)
            got = list(got[1].values()) if got and got[1] else None
            if got == want or got is None:
                return got == want
            known -= set(got) - set(want)
        return False
    multi_routes = [h for h, _, _ in rs if len(h) > 2]
    unexplained = [h for h in multi_routes if not flies(h)]
    detour = [h for h in unexplained if "-".join(DETOUR) in "-".join(h)]
    check("4 routes no set of known nodes explains: %s" % [h for h in unexplained if h not in detour], len(detour) == len(unexplained))
    check("4 the Thunder Bluff detour is no longer flown through Camp Taurajo: Travel.lua's finding is stale", detour)

    for pid, t in data["transports"].items():
        conts = {leg["c"] for leg in t["legs"]}
        check("5 transport %d: stops %s" % (pid, t["stops"]), len(t["stops"]) >= 1 and all(s["wait"] > 0 and s["c"] in conts for s in t["stops"]))
    for tid, l in data["lifts"].items():
        rise = max(f[3] for f in l["frames"]) - min(f[3] for f in l["frames"])
        check("5 lift %d: period %d, rise %.1f" % (tid, l["period"], rise), l["period"] > 0 and len(l["frames"]) >= 2)
    check("5 entrances on continents", data["entrances"] and all(e["c"] in (0, 1) for e in data["entrances"].values()))

    print("travel: %d nodes, %d flights, %d transports, %d lifts, %d entrances; EG Link's %d direct flights within %.2f s "
          "(%d flown off their tracks), %d multi-hop within %.1f s of ours (median %.2f, %d timed late), %d of %d multi-hop routes flown as ours "
          "(%d through Camp Taurajo)" % (
              len(data["nodes"]), flights, len(data["transports"]), len(data["lifts"]), len(data["entrances"]), len(direct),
              worst, len(faster), len(near), LATE, statistics.median(near), late,
              len(multi_routes) - len(unexplained), len(multi_routes), len(detour)))
    for p in problems:
        print("FAILED:", p)
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
