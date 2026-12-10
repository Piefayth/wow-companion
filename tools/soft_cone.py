"""The soft target's cone, measured: how far from the player's facing a creature or object can be
and still be soft-targeted, per soft kind and arc setting (Harvest's soft lines, schema 23,
addon/Harvest/Soft.lua).

    python -I tools/guard.py tools/soft_cone.py

A soft line names what the game soft-targeted, where the player stood and the way they faced.
Against a thing with a known spot (a creature's vendor, trainer or other window's place, the
player standing at it: within an interaction window's reach; a world object's soft-interact
place), the angle between the facing and the bearing to the spot is one sample. The cone's
half-angle is at least the largest angle seen (less the spot's own spread, said beside it).
GetPlayerFacing is radians, 0 north, growing counterclockwise (Blizzard's minimap arrow turns by
it); a map's x grows east and its y south.
"""
import math
import os
import statistics
import sys
from collections import defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import harvest  # noqa: E402

SPOT = ("vendor", "trainer")  # a window the player opened standing at the creature


def bearing_off(facing, px, py, sx, sy):
    """Degrees from the facing to the spot (signed, + counterclockwise), and the yards to it;
    places in yards, x east and y south."""
    dx, dy = sx - px, sy - py
    toward = math.atan2(-dx, -dy)  # the facing that would point at the spot
    off = (toward - facing + math.pi) % (2 * math.pi) - math.pi
    return math.degrees(off), math.hypot(dx, dy)


def spots(recs):
    """{(src, id, map): (x, y, spread in thousandths)} from the windows opened at creatures and
    the objects soft-interacted."""
    seen = defaultdict(list)
    for r in recs:
        if r["kind"] in SPOT and r.get("npc") and r.get("x") is not None:
            seen[("npc", r["npc"], r["map"])].append((r["x"], r["y"]))
        elif r["kind"] in ("dialog", "object") and r.get("id") and r.get("x") is not None:
            seen[(r.get("src"), r["id"], r["map"])].append((r["x"], r["y"]))
    out = {}
    for k, pts in seen.items():
        mx, my = statistics.median(p[0] for p in pts), statistics.median(p[1] for p in pts)
        out[k] = (mx, my, max(math.hypot(p[0] - mx, p[1] - my) for p in pts))
    return out


def samples(recs):
    """Each soft line of a thing with a spot: (soft kind, arc, degrees off the facing, yards)."""
    yards = harvest.map_yards()
    known = spots(recs)
    out = []
    for r in recs:
        if r["kind"] != "soft" or r.get("facing") is None or r.get("x") is None or r.get("map") not in yards:
            continue
        k = (r.get("src"), r.get("id"), r["map"])
        if k not in known:
            continue
        w, h = yards[r["map"]]
        sx, sy, _ = known[k]
        off, dist = bearing_off(r["facing"], r["x"] / 1000 * w, r["y"] / 1000 * h, sx / 1000 * w, sy / 1000 * h)
        out.append((r["soft"], r.get("arc"), off, dist))
    return out


def main():
    recs = harvest.read()
    soft = [r for r in recs if r["kind"] == "soft"]
    print("soft lines", len(soft), "with a facing", sum(1 for r in soft if r.get("facing") is not None))
    by = defaultdict(list)
    for kind, arc, off, dist in samples(recs):
        by[(kind, arc)].append((abs(off), off, dist))
    if not by:
        print("no soft line of a thing with a known spot yet: player/research/soft-cone-calibration.md")
    for (kind, arc), xs in sorted(by.items(), key=lambda kv: (kv[0][0], kv[0][1] or -1)):
        xs.sort()
        a = [x[0] for x in xs]
        print("%-8s arc %s: %d samples, |off| median %.0f, 90%% %.0f, largest %.0f deg; signed mean %+.0f; yards median %.1f" % (
            kind, arc, len(a), statistics.median(a), a[int(0.9 * (len(a) - 1))], a[-1],
            statistics.mean(x[1] for x in xs), statistics.median(x[2] for x in xs)))


if __name__ == "__main__":
    main()
