"""Travel facts from the game client's own tables, for our own navigation: the flight masters' nodes and
every flight path with its track, the boats' and zeppelins' courses and stops, the lifts' cycles and the
dungeons' entrances, written as addon/WowCompanion_Travel/TravelData.lua (read by Travel.lua there).

    python -I tools/guard.py tools/nav/travel.py          builds and writes it, and prints what it holds
    build() -> the data as Python values (tools/test_travel.py holds the written file to it)

From the tables of the client's running build (`wow-companion items`, wago.tools):
  TaxiNodes      a node's continent, place and height, and side by the mount its masters give: the
                 gryphon's (MountCreatureID_1) Alliance's, the wind rider's (_0) Horde's, both both
                 (Stormwind is 2, Orgrimmar 23); a node no kept flight path names is left out (old,
                 quest-only and transports' nodes)
  TaxiPath, TaxiPathNode
                 every path's points, in order. A flight path (two masters' nodes, not one node to
                 itself: those are quests' scripted flights) is kept as its length, its base cost, its
                 second and next to last points (a flight through a node joins its paths there,
                 Travel.lua) and its track for drawing (TRACK yards off the points at most, its ends
                 whole). A path with stops (a point flagged STOP, with its Delay in seconds: only
                 transports' paths have them) at two places or more is a boat's or zeppelin's loop: its
                 course in legs (a new leg at another continent, and after a point flagged TELEPORT,
                 where the transport is moved: t301's 13,685 yd between Grom'gol and Undercity; the
                 loop's wrap from its last point to its first is no leg either: t301's is 14,268 yd)
                 and its stops with their waits and the legs' yards to the next stop. How fast a transport goes is the server's, so its loop's period is not
                 here: Harvest's ride records measure it (player/research/own-navigation-plan-2026-12-05.md)
  TransportAnimation
                 each lift's (and the tram's) frames: the time into its cycle and its offset from its
                 place, so its period and its rise; where it stands is the server's, learned from play
  Map            each instance's entrance outside: the place a ghost walks to (Corpse_0, Corpse_1 on
                 CorpseMapID), but a map the client names "<unused>"
And from play, EG Link's players' flights (CC BY 4.0: eglink_pack.combined(), their most often timed
seconds of each path flown direct, and how many players' files timed it):
  speed          the median of their direct flights' tracks' yards over their seconds (29.96 yd/s)
  seconds        a path's own, where theirs is off its track's yards at that speed by more than DIRECT:
                 the server flies another track there (The Sepulcher to Tarren Mill: 74 s by three
                 players, 95.7 along the client's track); credited in the addon's LICENSE-DATA.txt
Names are the client's English ones (enUS), for the words a planner says until the game names them.
"""
import math
import os
import statistics
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "data"))
import eglink_pack  # noqa: E402
import game  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

TELEPORT = 1     # TaxiPathNode.Flags bit: the transport is moved from here to the next point
STOP = 2         # TaxiPathNode.Flags bit: the transport waits here, Delay seconds
DIRECT = 1.5     # seconds: a timed flight off its track by more is another track (a timing is whole seconds, its
                 # start and end each a moment of the game's: the 127 others' worst is 1.2)
TRACK = 5.0      # yards: a drawn track's greatest distance from the path's own points
OUT = os.path.join(ROOT, "addon", "WowCompanion_Travel", "TravelData.lua")
LICENSE = os.path.join(ROOT, "addon", "WowCompanion_Travel", "LICENSE-DATA.txt")


def _side(r):
    h, a = r["MountCreatureID_0"] != "0", r["MountCreatureID_1"] != "0"
    return {(True, False): "A", (False, True): "H", (True, True): "B"}.get((a, h))


def _point(r):
    return (float(r["Loc_0"]), float(r["Loc_1"]), float(r["Loc_2"]))


def _length(pts):
    return sum(math.dist(a, b) for a, b in zip(pts, pts[1:]))


def simplify(pts, tol=TRACK):
    """Douglas-Peucker over (x, y, z): the fewest of pts, ends kept, none of the rest farther than tol from it."""
    if len(pts) < 3:
        return list(pts)
    keep = [False] * len(pts)
    keep[0] = keep[-1] = True
    stack = [(0, len(pts) - 1)]
    while stack:
        a, b = stack.pop()
        pa, pb = pts[a], pts[b]
        ab = [pb[i] - pa[i] for i in range(3)]
        n = math.sqrt(sum(c * c for c in ab)) or 1e-9
        far, at = -1.0, None
        for k in range(a + 1, b):
            ap = [pts[k][i] - pa[i] for i in range(3)]
            t = max(0.0, min(1.0, sum(ap[i] * ab[i] for i in range(3)) / (n * n)))
            d = math.dist(pts[k], [pa[i] + t * ab[i] for i in range(3)])
            if d > far:
                far, at = d, k
        if far > tol:
            keep[at] = True
            stack += [(a, at), (at, b)]
    return [p for p, k in zip(pts, keep) if k]


def routes():
    """EG Link's players' routes, every build combined: (hops as node ids from the start, their most often
    timed seconds or None, how many players' files)."""
    out = []
    for a, tos in sorted(eglink_pack.combined().route.items()):
        for b, r in sorted(tos.items()):
            if r["hops"]:
                seconds = max(r["seconds"].items(), key=lambda kv: (kv[1], -kv[0]))[0] if r["seconds"] else None
                out.append((list(r["hops"]), seconds, r.get("sources", 0)))
    return out


def build():
    nodes = {}
    for r in game.db2_table("TaxiNodes"):
        nodes[int(r["ID"])] = {"c": int(r["ContinentID"]), "x": float(r["Pos_0"]), "y": float(r["Pos_1"]),
                               "z": float(r["Pos_2"]), "side": _side(r), "name": r["Name_lang"]}
    points = {}
    for r in game.db2_table("TaxiPathNode"):
        points.setdefault(int(r["PathID"]), []).append(r)
    for pid in points:
        points[pid].sort(key=lambda r: int(r["NodeIndex"]))
    flights, transports = {}, {}
    for r in game.db2_table("TaxiPath"):
        pid, a, b = int(r["ID"]), int(r["FromTaxiNode"]), int(r["ToTaxiNode"])
        rows = points.get(pid)
        if not rows:
            continue
        if any(int(p["Flags"]) & STOP for p in rows):
            legs, stops, leg_of, moved = [], [], [], False
            for p in rows:
                c = int(p["ContinentID"])
                if moved or not legs or legs[-1]["c"] != c:
                    legs.append({"c": c, "points": []})
                legs[-1]["points"].append(_point(p))
                if int(p["Flags"]) & STOP:
                    stops.append({"c": c, "at": _point(p), "wait": int(p["Delay"]), "row": len(leg_of)})
                leg_of.append(len(legs) - 1)
                moved = bool(int(p["Flags"]) & TELEPORT)
            if len(stops) < 2:
                continue  # a loop that stops at one place carries nobody anywhere (Naxxramas's)
            # the yards sailed from each point to the next: none where a leg ends, nor from the last point to the first
            sailed = [math.dist(_point(a), _point(b)) if leg_of[i] == leg_of[i + 1] else 0.0
                      for i, (a, b) in enumerate(zip(rows, rows[1:]))] + [0.0]
            at = [s.pop("row") for s in stops]
            for si, s in enumerate(stops):
                end = at[(si + 1) % len(at)]
                span = range(at[si], end) if at[si] < end else list(range(at[si], len(rows))) + list(range(end))
                s["nextYards"] = round(sum(sailed[i] for i in span), 1)
            for k, leg in enumerate(legs):
                leg["yards"] = sum(y for y, of in zip(sailed, leg_of) if of == k)
                leg["points"] = simplify(leg["points"])
            transports[pid] = {"legs": legs, "stops": stops}
            continue
        if a == b or a not in nodes or b not in nodes or not nodes[a]["side"] or not nodes[b]["side"]:
            continue
        pts = [_point(p) for p in rows]
        flights.setdefault(a, {})[b] = {"yards": _length(pts), "cost": int(r["Cost"]), "track": simplify(pts),
                                        "second": pts[1], "penult": pts[-2]}
    timed = [(flights[h[0]][h[1]], t, n) for h, t, n in routes() if t and len(h) == 2 and h[1] in flights.get(h[0], {})]
    speed = statistics.median(f["yards"] / t for f, t, _ in timed)
    for f, t, n in timed:
        if abs(f["yards"] / speed - t) > DIRECT:
            f["seconds"], f["players"] = t, n
    used = {a for a in flights} | {b for tos in flights.values() for b in tos}
    nodes = {i: n for i, n in nodes.items() if i in used}
    lifts = {}
    for r in game.db2_table("TransportAnimation"):
        lifts.setdefault(int(r["TransportID"]), []).append((int(r["TimeIndex"]), float(r["Pos_0"]), float(r["Pos_1"]),
                                                            float(r["Pos_2"])))
    lifts = {t: {"period": max(f[0] for f in frames), "frames": sorted(frames)} for t, frames in lifts.items()}
    entrances = {}
    for r in game.db2_table("Map"):
        if r["InstanceType"] in ("1", "2") and r["CorpseMapID"] not in ("", "-1") and (r["Corpse_0"], r["Corpse_1"]) != ("0", "0") \
                and not r["MapName_lang"].startswith("<unused>"):
            entrances[int(r["ID"])] = {"c": int(r["CorpseMapID"]), "x": float(r["Corpse_0"]), "y": float(r["Corpse_1"]),
                                       "name": r["MapName_lang"]}
    pois = {}
    for r in game.db2_table("AreaPOI"):
        if r["ContinentID"] in ("0", "1") and r["Name_lang"]:
            pois[int(r["ID"])] = {"c": int(r["ContinentID"]), "x": float(r["Pos_0"]), "y": float(r["Pos_1"]),
                                  "z": float(r["Pos_2"]), "name": r["Name_lang"]}
    return {"build": game.BUILD, "speed": round(speed, 2), "nodes": nodes, "flights": flights, "transports": transports, "lifts": lifts,
            "entrances": entrances, "pois": pois}


CREDIT = """WoW Companion: Travel, its data
==============================

TravelData.lua is made by tools/nav/travel.py in the WoW Companion repository from the game client's
own tables (World of Warcraft (c) Blizzard Entertainment: names, places and tracks are Blizzard's).

The flights' `speed`, and `seconds` and `players` where a flight is off its client track, are from Efficient
Games (https://efficient.games), licensed under CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/):
EG Link output for World of Warcraft: Forever, https://github.com/JIVESCORP/eg-link-output-wowf, at the
commit tools/data/eglink.py pins, every build combined as the Compendium's pack combines them. Changes
made: of each flight its players flew direct, the most often timed seconds and how many players' files
timed it; the speed is their median over the client's tracks.
"""


def _num(v):
    return ("%.2f" % v).rstrip("0").rstrip(".") if isinstance(v, float) else str(v)


def _str(s):
    return '"%s"' % s.replace("\\", "\\\\").replace('"', '\\"')


def _flat(pts):
    return "{" + ",".join(_num(c) for p in pts for c in p) + "}"


def lua(d):
    out = ["-- Generated by tools/nav/travel.py from the game client's own tables (build %s) and EG Link's players' timed" % d["build"],
           "-- flights (CC BY 4.0: LICENSE-DATA.txt); never edited by hand. What each table holds is Travel.lua's header.",
           "-- dev-load: never (generated travel facts and their derived routes load together at a reload)",
           "WowCompanionNavData = WowCompanionNavData or {", "build = %s," % _str(d["build"]), "speed = %s," % _num(d["speed"]), "nodes = {"]
    for i, n in sorted(d["nodes"].items()):
        out.append("[%d]={c=%d,x=%s,y=%s,z=%s,side=%s,name=%s}," % (i, n["c"], _num(n["x"]), _num(n["y"]), _num(n["z"]),
                                                                    _str(n["side"]) if n["side"] else "nil", _str(n["name"])))
    out.append("},\nflights = {")
    for a, tos in sorted(d["flights"].items()):
        out.append("[%d]={" % a)
        for b, f in sorted(tos.items()):
            timed = ",seconds=%d,players=%d" % (f["seconds"], f["players"]) if "seconds" in f else ""
            out.append("[%d]={yards=%s,cost=%d%s,second=%s,penult=%s,track=%s}," % (
                b, _num(f["yards"]), f["cost"], timed, _flat([f["second"]]), _flat([f["penult"]]), _flat(f["track"])))
        out.append("},")
    out.append("},\ntransports = {")
    for pid, t in sorted(d["transports"].items()):
        legs = ",".join("{c=%d,yards=%s,points=%s}" % (l["c"], _num(l["yards"]), _flat(l["points"])) for l in t["legs"])
        stops = ",".join("{c=%d,x=%s,y=%s,z=%s,wait=%d,nextYards=%s}" % ((s["c"],) + tuple(_num(v) for v in s["at"]) + (s["wait"], _num(s["nextYards"]))) for s in t["stops"])
        out.append("[%d]={legs={%s},stops={%s}}," % (pid, legs, stops))
    out.append("},\nlifts = {")
    for t, l in sorted(d["lifts"].items()):
        out.append("[%d]={period=%d,frames=%s}," % (t, l["period"], _flat(l["frames"])))
    out.append("},\nentrances = {")
    for m, e in sorted(d["entrances"].items()):
        out.append("[%d]={c=%d,x=%s,y=%s,name=%s}," % (m, e["c"], _num(e["x"]), _num(e["y"]), _str(e["name"])))
    out.append("},\npois = {")
    for i, p in sorted(d["pois"].items()):
        out.append("[%d]={c=%d,x=%s,y=%s,z=%s,name=%s}," % (i, p["c"], _num(p["x"]), _num(p["y"]), _num(p["z"]), _str(p["name"])))
    out.append("},\n}\n")
    return "\n".join(out)


def write(d=None):
    d = d or build()
    text = lua(d)
    with open(OUT + ".part", "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    os.replace(OUT + ".part", OUT)
    with open(LICENSE, "w", encoding="utf-8", newline="\n") as f:
        f.write(CREDIT)
    return d, len(text)


if __name__ == "__main__":
    d, size = write()
    nf = sum(len(v) for v in d["flights"].values())
    pts = sum(len(f["track"]) for v in d["flights"].values() for f in v.values())
    print("build %s: %d nodes, %d flight paths (%d track points), %d transports, %d lifts, %d entrances: %.0f KB" % (
        d["build"], len(d["nodes"]), nf, pts, len(d["transports"]), len(d["lifts"]), len(d["entrances"]), size / 1024.0))
