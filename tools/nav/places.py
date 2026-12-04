"""Where players arrive on a map, from the client's own tables: the walks' starting places.

    seeds(map id) -> [(x, y, z)]   world yards: every flight master's and transport's node of the
                                   map (TaxiNodes). Graveyards are the server's (the client of
                                   this build has no WorldSafeLocs table): not here.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import gamedata  # noqa: E402


def seeds(map_id):
    out = []
    for r in gamedata.table("TaxiNodes"):
        if int(r["ContinentID"]) == map_id:
            out.append((float(r["Pos_0"]), float(r["Pos_1"]), float(r["Pos_2"])))
    return out
