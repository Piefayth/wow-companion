"""Travel facts from the game client's own tables, for our own navigation: the flight masters' nodes and
every flight path with its track, the boats' and zeppelins' courses and stops, the lifts' cycles and the
dungeons' entrances, written as addon/WowCompanion_Nav/TravelData.lua (read by Travel.lua there).

    python -I tools/nav/travel.py          builds and writes it, and prints what it holds
    build() -> the data as Python values (tools/test_travel.py holds the written file to it)

From the tables of the client's running build (gamedata.py, wago.tools), nothing else:
  TaxiNodes      a node's continent, place and height, and side: a node with Alliance's mount only is
                 Alliance's (MountCreatureID_0), Horde's only Horde's (_1), both both, neither a
                 transport's (no master stands there)
  TaxiPath, TaxiPathNode
                 every path's points, in order. A flight path (both ends masters' nodes) is kept as its
                 length, its base cost, its second and next to last points (a flight through a node
                 joins its paths there, Travel.lua) and its track for drawing (TRACK yards off the
                 points at most, its ends whole). A path
                 with stops (a point flagged STOP, with its Delay in seconds: only transports' paths
                 have them) is a transport's loop: its course, a leg a continent (a boat crossing to
                 another continent jumps from one leg to the next), and its stops with their waits.
                 How fast a transport goes is the server's, so its loop's period is not here: Harvest's
                 ride records measure it (player/research/own-navigation-plan-2026-12-05.md)
  TransportAnimation
                 each lift's (and the tram's) frames: the time into its cycle and its offset from its
                 place, so its period and its rise; where it stands is the server's, learned from play
  Map            each instance's entrance outside: the place a ghost walks to (Corpse_0, Corpse_1 on
                 CorpseMapID)
And one thing play shows: how long a flight takes, as EG Link's players timed it (CC BY 4.0: the
Compendium's pack of their routes, addon/Compendium_EGLink/Data_route1.lua, its most often timed seconds
and how many players' files): a flight path a player timed flown direct keeps their seconds (`seconds`,
`players`), since the server's track is not always the client's (The Sepulcher to Tarren Mill: 74 s by
three players, 95.7 s along the client's track). Credited in the addon's LICENSE-DATA.txt.
Names are the client's English ones (enUS), for the words a planner says until the game names them.
"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import gamedata  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ROUTES = os.path.join(ROOT, "addon", "Compendium_EGLink", "Data_route1.lua")

STOP = 2         # TaxiPathNode.Flags bit: the transport waits here, Delay seconds
TRACK = 5.0      # yards: a drawn track's greatest distance from the path's own points
OUT = os.path.join(ROOT, "addon", "WowCompanion_Nav", "TravelData.lua")
LICENSE = os.path.join(ROOT, "addon", "WowCompanion_Nav", "LICENSE-DATA.txt")


def _side(r):
    a, h = r["MountCreatureID_0"] != "0", r["MountCreatureID_1"] != "0"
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
    """EG Link's routes as the Compendium's pack holds them: (hops as node ids, seconds or None, players)."""
    import re
    out = []
    for _, body in re.findall(r'd\[(\d+)\]="([^"]*)"', open(ROUTES, encoding="utf-8").read()):
        for part in body.split(";"):
            f = part.split(",")
            if f[3]:
                out.append(([int(h) for h in f[3].split("-")], int(f[2]) if f[2] else None, int(f[5] or 0)))
    return out


def build():
    nodes = {}
    for r in gamedata.table("TaxiNodes"):
        nodes[int(r["ID"])] = {"c": int(r["ContinentID"]), "x": float(r["Pos_0"]), "y": float(r["Pos_1"]),
                               "z": float(r["Pos_2"]), "side": _side(r), "name": r["Name_lang"]}
    points = {}
    for r in gamedata.table("TaxiPathNode"):
        points.setdefault(int(r["PathID"]), []).append(r)
    for pid in points:
        points[pid].sort(key=lambda r: int(r["NodeIndex"]))
    flights, transports = {}, {}
    for r in gamedata.table("TaxiPath"):
        pid, a, b = int(r["ID"]), int(r["FromTaxiNode"]), int(r["ToTaxiNode"])
        rows = points.get(pid)
        if not rows:
            continue
        if any(int(p["Flags"]) & STOP for p in rows):
            legs, stops = [], []
            for p in rows:
                c = int(p["ContinentID"])
                if not legs or legs[-1]["c"] != c:
                    legs.append({"c": c, "points": []})
                legs[-1]["points"].append(_point(p))
                if int(p["Flags"]) & STOP:
                    stops.append({"c": c, "at": _point(p), "wait": int(p["Delay"])})
            for leg in legs:
                leg["yards"] = _length(leg["points"])
                leg["points"] = simplify(leg["points"])
            transports[pid] = {"legs": legs, "stops": stops}
            continue
        if a not in nodes or b not in nodes or not nodes[a]["side"] or not nodes[b]["side"]:
            continue
        pts = [_point(p) for p in rows]
        flights.setdefault(a, {})[b] = {"yards": _length(pts), "cost": int(r["Cost"]), "track": simplify(pts),
                                        "second": pts[1], "penult": pts[-2]}
    for hops, seconds, players in routes():
        f = flights.get(hops[0], {}).get(hops[-1]) if len(hops) == 2 else None
        if f and seconds:
            f["seconds"], f["players"] = seconds, players
    lifts = {}
    for r in gamedata.table("TransportAnimation"):
        lifts.setdefault(int(r["TransportID"]), []).append((int(r["TimeIndex"]), float(r["Pos_0"]), float(r["Pos_1"]),
                                                            float(r["Pos_2"])))
    lifts = {t: {"period": max(f[0] for f in frames), "frames": sorted(frames)} for t, frames in lifts.items()}
    entrances = {}
    for r in gamedata.table("Map"):
        if r["InstanceType"] in ("1", "2") and r["CorpseMapID"] not in ("", "-1") and (r["Corpse_0"], r["Corpse_1"]) != ("0", "0"):
            entrances[int(r["ID"])] = {"c": int(r["CorpseMapID"]), "x": float(r["Corpse_0"]), "y": float(r["Corpse_1"]),
                                       "name": r["MapName_lang"]}
    return {"build": gamedata.game_build(), "nodes": nodes, "flights": flights, "transports": transports, "lifts": lifts,
            "entrances": entrances}


CREDIT = """WoW Companion: Navigation, its data
==================================

TravelData.lua is made by tools/nav/travel.py in the WoW Companion repository from the game client's
own tables (World of Warcraft (c) Blizzard Entertainment: names, places and tracks are Blizzard's).

The flights' `seconds` and `players` are from Efficient Games (https://efficient.games), licensed under
CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/): EG Link output for World of Warcraft: Forever,
https://github.com/JIVESCORP/eg-link-output-wowf, as the Compendium's pack of it holds them
(addon/Compendium_EGLink, whose LICENSE-DATA.txt names the commit). Changes made: of each flight its
players flew direct, the most often timed seconds and how many players' files timed it, nothing else.
"""


def _num(v):
    return ("%.2f" % v).rstrip("0").rstrip(".") if isinstance(v, float) else str(v)


def _str(s):
    return '"%s"' % s.replace("\\", "\\\\").replace('"', '\\"')


def _flat(pts):
    return "{" + ",".join(_num(c) for p in pts for c in p) + "}"


def lua(d):
    out = ["-- Generated by tools/nav/travel.py from the game client's own tables (build %s); never edited by hand." % d["build"],
           "-- What each table holds is Travel.lua's header.",
           "WowCompanionNavData = {", "build = %s," % _str(d["build"]), "nodes = {"]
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
        stops = ",".join("{c=%d,x=%s,y=%s,z=%s,wait=%d}" % ((s["c"],) + tuple(_num(v) for v in s["at"]) + (s["wait"],)) for s in t["stops"])
        out.append("[%d]={legs={%s},stops={%s}}," % (pid, legs, stops))
    out.append("},\nlifts = {")
    for t, l in sorted(d["lifts"].items()):
        out.append("[%d]={period=%d,frames=%s}," % (t, l["period"], _flat(l["frames"])))
    out.append("},\nentrances = {")
    for m, e in sorted(d["entrances"].items()):
        out.append("[%d]={c=%d,x=%s,y=%s,name=%s}," % (m, e["c"], _num(e["x"]), _num(e["y"]), _str(e["name"])))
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
