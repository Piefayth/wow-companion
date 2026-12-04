"""tools/plates.py against a simulated probe save: a creature at a known spot, a player walking
spokes round it and past it at two speeds, plates that come at one reach and go at another a
fixed latency late, interaction rings, and a camera putting the plate on the screen. The
analysis must give back what the simulation was built with.

    python -I tools/test_plates.py
"""
import math
import os
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import plates  # noqa: E402

GUID = "Creature-0-1-1454-1-3296-0000AAAA01"
SPOT = (500.0, 400.0, 10.0)
REACH_IN, REACH_OUT, LATENCY = 45.0, 46.5, 0.12
RING1, RING2 = 28.0, 9.0
CAM = (960.0, 8.0, 0.25, 0.0, 1.5)
SCREEN = (1920.0, 1080.0)
LADDER = [(1251, 15.0), (835, 30.0)]  # item range rungs: id, yards
UI = 0.7111  # UIParent's effective scale


def walk(legs, speed_of):
    """The player's path: [(seconds, east, south, z, facing)] at 50 ms, along legs [(a, b)]."""
    out, t = [], 0.0
    for (a, b), speed in zip(legs, speed_of):
        d = math.hypot(b[0] - a[0], b[1] - a[1])
        facing = math.atan2(-(b[0] - a[0]), -(b[1] - a[1]))  # 0 north (south falling), west positive
        steps = max(1, int(d / speed / plates.POLL))
        for i in range(steps + 1):
            u = i / steps
            out.append((t, a[0] + u * (b[0] - a[0]), a[1] + u * (b[1] - a[1]), SPOT[2], facing))
            t += plates.POLL
        t += 1.0  # a pause between legs
    return out


def lines_of(path, who):
    """The probe's lines for the path: P each poll, A/R at the reach crossing plus the latency,
    N while the plate is up, S each poll while it is on the screen."""
    out = []
    up, bits, ranges, look = False, None, None, None
    pending = None  # (time, kind)
    prev_d = None
    for i, (t, e, s, z, f) in enumerate(path):
        ms = int(round(t * 1000))
        out.append("P %d %.3f %.3f %.3f %.3f %.3f %.4f" % (ms, e, s, z, 1000 - s, 2000 - e, f))
        d = math.hypot(e - SPOT[0], s - SPOT[1])
        if prev_d is not None:
            if not up and pending is None and prev_d >= REACH_IN > d:
                # the crossing between the polls, then the latency
                frac = (prev_d - REACH_IN) / (prev_d - d)
                pending = (path[i - 1][0] + frac * plates.POLL + LATENCY, "A")
            if up and pending is None and prev_d <= REACH_OUT < d:
                frac = (REACH_OUT - prev_d) / (d - prev_d)
                pending = (path[i - 1][0] + frac * plates.POLL + LATENCY, "R")
        prev_d = d
        if pending and pending[0] <= t:
            at = int(round(pending[0] * 1000))
            if pending[1] == "A":
                up, bits = True, None
                out.append("A %d %s - - 0 0" % (at, GUID))
            else:
                up = False
                out.append("R %d %s 0" % (at, GUID))
            pending = None
        if up:
            b = (1 if d < RING1 else 0) + (8 if d < RING1 else 0) + (6 if d < RING2 else 0)
            if b != bits:
                bits = b
                out.append("N %d %s %d" % (ms, GUID, b))
            k = "".join("1" if d < y else "0" for _, y in LADDER)
            if k != ranges:
                ranges = k
                out.append("K %d %s %s" % (ms, GUID, k))
            alpha = max(0.6, min(1.0, 0.6 + 0.4 * (40 - d) / 30))
            v = "%.3f 1.0000 5 0 0 - %.4f %.4f" % (alpha, UI, UI)
            if v != look:
                look = v
                out.append("V %d %s %s" % (ms, GUID, v))
            q = plates.project(CAM, (e, s, z, f), SPOT, None)
            if q and abs(q[0]) < SCREEN[0] / 2 and abs(q[1]) < SCREEN[1] / 2:
                out.append("S %d %s %.1f %.1f 0" % (ms, GUID, q[0] + SCREEN[0] / 2, q[1] + SCREEN[1] / 2))
    if who == "all":
        out.append("D %s 3296 %.2f,%.2f;%.2f,%.2f" % (GUID, SPOT[0] + 0.5, SPOT[1], SPOT[0] + 40, SPOT[1]))
    return out


def raw(step, who, path):
    return {"step": step, "who": who, "map": 1454, "w": 1403.0, "h": 935.0,
            "screen": {"w": SCREEN[0], "h": SCREEN[1]}, "cvars": {"nameplateMaxDistance": "45"},
            "checks": [{"kind": "item", "id": i, "max": y} for i, y in LADDER], "lines": lines_of(path, who)}


def spokes(speeds):
    legs, sp = [], []
    for k in range(8):
        a = k * math.pi / 4 + math.pi / 8  # each spoke inside one of the 8 sides
        far = (SPOT[0] + 60 * math.cos(a), SPOT[1] + 60 * math.sin(a))
        near = (SPOT[0] + 3 * math.cos(a), SPOT[1] + 3 * math.sin(a))
        speed = speeds[k % len(speeds)]
        legs += [(far, near), (near, far)]
        sp += [speed, speed]
    return walk(legs, sp)


def lua(db):
    """The save as the game writes it."""
    def v(x, ind):
        if isinstance(x, dict):
            return "{\n" + "".join('%s["%s"] = %s,\n' % (ind, k, v(x[k], ind + "\t")) for k in x) + ind[:-1] + "}"
        if isinstance(x, list):
            return "{\n" + "".join("%s%s, -- [%d]\n" % (ind, v(e, ind + "\t"), i + 1) for i, e in enumerate(x)) + ind[:-1] + "}"
        if isinstance(x, str):
            return '"' + x.replace("\\", "\\\\").replace('"', '\\"') + '"'
        return repr(x)
    return "\nHarvestPlateProbeDB = " + v(db, "\t") + "\n"


FAILS = []


def check(what, ok, got=""):
    print(("ok   " if ok else "FAIL ") + what + ("" if ok else "  (%s)" % got))
    if not ok:
        FAILS.append(what)


def main():
    truth_run = raw(1, GUID, spokes([2.5, 7.0]))
    # step 7: walking past it at 15 and 30 yd, the plate sweeping the screen (walking at it
    # keeps the plate in the middle, which fits any camera)
    sweep = raw(7, GUID, walk([((SPOT[0] - 60, SPOT[1] + 15), (SPOT[0] + 60, SPOT[1] + 15)),
                               ((SPOT[0] + 60, SPOT[1] - 30), (SPOT[0] - 60, SPOT[1] - 30))], [2.5, 2.5]))
    past = walk([((SPOT[0] - 70, SPOT[1] + 20), (SPOT[0] + 70, SPOT[1] + 20))], [7.0])
    all_run = raw(8, "all", past)
    with tempfile.TemporaryDirectory() as d:
        path = os.path.join(d, "Harvest_PlateProbe.lua")
        open(path, "w", encoding="utf-8").write(lua({"runs": [truth_run, sweep, all_run]}))
        db = plates.load(path)
    check("the save reads back", len(db["runs"]) == 3, len(db["runs"]))
    runs = [plates.Run(r, i + 1) for i, r in enumerate(db["runs"])]

    measured = [r for r in runs if r.who != "all"]
    truth = plates.truths(measured)
    t = truth.get(GUID)
    check("a truth for the creature", t is not None)
    off = math.hypot(t["x"] - SPOT[0], t["y"] - SPOT[1])
    check("truth within 0.3 yd", off < 0.3, off)
    check("ring radius solved near 28", abs(t["r"] - RING1) < 0.5, t["r"])
    check("all 8 sides crossed", t["sides"] == 8, t["sides"])

    ring = plates.rings(measured, truth)
    ds = [plates.dist(truth[g], p) for g, p in ring.get("interaction 2", [])]
    check("interaction 2's ring near 9", ds and abs(sum(ds) / len(ds) - RING2) < 0.5, ds[:3])

    for i, y in LADDER:
        ds = [plates.dist(truth[g], p) for g, p in ring.get("item %d (%d yd said)" % (i, y), [])]
        check("ladder rung %d crosses near %d yd" % (i, y), ds and abs(sum(ds) / len(ds) - y) < 0.5, ds[:3])

    es = plates.edges(measured, truth)
    fit = plates.reach_fit(es)
    check("a reach fit", fit is not None)
    check("reach coming near 45", abs(fit["in"] - REACH_IN) < 0.4, fit)
    check("reach going near 46.5", abs(fit["out"] - REACH_OUT) < 0.4, fit)
    check("latency near 0.12 s", abs(fit["latency"] - LATENCY) < 0.04, fit)

    count, inside = plates.causes(runs, truth, fit)
    check("every plate went at the reach", set(count) == {"at the reach"} and not inside, count)

    cam = plates.camera_fit(plates.views(measured, truth))
    check("a camera fit", cam is not None)
    check("bearing error under 0.3 deg", cam["bearing"] < 0.3, cam)

    rows = plates.fixes(runs, truth, fit, {"r": t["r"], "rms": t["rms"]}, cam)
    row = [r for r in rows if r["run"] == 3 and r["guid"] == GUID]
    check("the walk-by is placed", bool(row))
    together = row[0]["by"].get("together")
    miss = math.hypot(together[0][0] - SPOT[0], together[0][1] - SPOT[1])
    check("together within 1.5 yd of the spot", miss < 1.5, miss)
    edges_only = row[0]["by"].get("edges")
    check("plate edges alone from one straight walk-by are two mirrored minima", edges_only and len(edges_only) >= 2, edges_only)

    p = plates.precision(runs)
    check("thousandths lose under 1 yd on this map", p and p[2] < 1.0, p)
    text = plates.report(runs)
    check("the report gives the effective scale by distance", "effective scale by true distance" in text and "%.4f" % UI in text)
    check("the report says every part", all(k in text for k in ("TRUTH", "REACH", "WHY PLATES WENT", "BEARINGS", "FIXES", "PRECISION")))
    print("%d failed" % len(FAILS) if FAILS else "all passed")
    return 1 if FAILS else 0


if __name__ == "__main__":
    sys.exit(main())
