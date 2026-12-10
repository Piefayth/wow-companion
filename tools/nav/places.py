"""Where players arrive on a map, from the client's own tables: the walks' starting places, and every travel place
packed offline for the planner's component pre-check.

    seeds(map id) -> [(x, y, z)]   world yards: every flight master's and transport's node of the
                                   map (TaxiNodes). Graveyards are the server's (the client of
                                   this build has no WorldSafeLocs table): not here.
    travel(map id) -> [(id, x, y, z)]  every fixed travel place on map_id (flight masters "n<id>",
                                   transport docks "t<id>.<stop>", dungeon entrances "in<map>",
                                   lifts "l<id>.<stop>") read from TravelData.lua and Travel.lua.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
ROOT = os.path.dirname(TOOLS)
sys.path.insert(0, TOOLS)
import gamedata  # noqa: E402
import luagame  # noqa: E402


def seeds(map_id):
    out = []
    for r in gamedata.table("TaxiNodes"):
        if int(r["ContinentID"]) == map_id:
            out.append((float(r["Pos_0"]), float(r["Pos_1"]), float(r["Pos_2"])))
    return out


def travel(map_id):
    """Fixed travel places on map_id as (id, x, y, z or None), read from TravelData.lua and Travel.lua."""
    lua = luagame.runtime()
    lua.execute("WC = {}")
    tdir = os.path.join(ROOT, "addon", "WowCompanion_Travel")
    for name in ("TravelData.lua", "Travel.lua"):
        with open(os.path.join(tdir, name), encoding="utf-8") as fh:
            lua.execute(fh.read())
    D = lua.globals().WC.Travel.Data
    out = []
    if D.nodes:
        for n, e in sorted(D.nodes.items()):
            if int(e.c) == map_id:
                out.append(("n%d" % int(n), float(e.x), float(e.y), float(e.z) if e.z is not None else None))
    if D.transports:
        for tid, tr in sorted(D.transports.items()):
            if tr.docks:
                for k in range(1, len(tr.docks) + 1):
                    s = tr.docks[k]
                    if int(s.c) == map_id:
                        out.append(("t%d.%d" % (int(tid), k), float(s.x), float(s.y), float(s.z) if s.z is not None else None))
    if D.entrances:
        for m, e in sorted(D.entrances.items()):
            if int(e.c) == map_id:
                out.append(("in%d" % int(m), float(e.x), float(e.y), float(e.z) if e.z is not None else None))
    if D.liftLinks:
        for lid, lf in sorted(D.liftLinks.items()):
            if lf.stops:
                for k in range(1, len(lf.stops) + 1):
                    s = lf.stops[k]
                    if int(s.c) == map_id:
                        out.append(("l%d.%d" % (int(lid), k), float(s.x), float(s.y), float(s.z) if s.z is not None else None))
    return out
