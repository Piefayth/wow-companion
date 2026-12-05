"""The ground this player walked, as world points: Harvest's journal (tools/harvest.py), read only.

    points(map id) -> [(x, y, z or None, err)]   every "at" record made on foot on a zone map drawn
        whole from one region of that instance map (UiMapAssignment): world yards, the height where
        the journal has one, err the yards the record's rounding leaves open (it keeps thousandths
        of the zone map).
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import gamedata  # noqa: E402
import harvest  # noqa: E402


def points(map_id):
    regions = {}
    for ui, rows in gamedata.by(gamedata.table("UiMapAssignment"), "UiMapID").items():
        a = rows[0]
        whole = [float(a[k]) for k in ("UiMin_0", "UiMin_1", "UiMax_0", "UiMax_1")] == [0, 0, 1, 1]
        if len(rows) == 1 and whole and int(a["MapID"]) == map_id:
            regions[int(ui)] = [float(a["Region_%d" % i]) for i in range(6)]
    out = []
    for rec in harvest.read():
        r = regions.get(rec.get("map")) if rec["kind"] == "at" else None
        if r is None or rec.get("as") or rec.get("x") is None:
            continue
        wide, tall = r[4] - r[1], r[3] - r[0]
        x = r[3] - rec["y"] / 1000.0 * tall
        y = r[4] - rec["x"] / 1000.0 * wide
        out.append((x, y, rec.get("z"), max(wide, tall) / 2000.0 * 1.5))
    return out


if __name__ == "__main__":
    for m in (0, 1):
        p = points(m)
        print("map %d: %d points on foot, %d with a height" % (m, len(p), sum(1 for q in p if q[2] is not None)))
