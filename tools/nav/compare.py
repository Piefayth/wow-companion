"""Our walking maps measured: against Polestar's, cell by cell, and against the ground the player walked.

    python tools/nav/compare.py polestar <map id> <x0> <y0> <x1> <y1> [--examples N]
    python tools/nav/compare.py polestar zone <uiMapID> [--examples N]
        every cell of the world box (yards; UnitPosition's frame; a zone map's own box, UiMapAssignment):
        ground or not in each, how many levels each counts, and the heights apart, with examples of
        the disagreements as world points
    python tools/nav/compare.py walked <map id>
        every point of Harvest's journal on the map (on foot, with its height when it has one):
        whether a reached level of ours is under it

Polestar's maps are read by running its own engine (polestar_ref.py), only here, only to measure.
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import reach  # noqa: E402
import surfaces  # noqa: E402
from geometry import TILE, UNIT, corner  # noqa: E402


def tile_of(x, y):
    return int(32 - y / TILE), int(32 - x / TILE)


def ours(lv, tx, ty, reached=True):
    """A tile of ours as Sources.lua's Ground would say it: kind (128,128), count (128,128), and the levels' (cell, z)."""
    t = lv.get((tx, ty))
    kind = np.zeros(128 * 128, np.uint8)
    count = np.zeros(128 * 128, np.int32)
    if t is None:
        return kind.reshape(128, 128), count.reshape(128, 128), np.zeros(0, np.int64), np.zeros(0)
    keep = t["reached"] if reached else np.ones(len(t["cell"]), bool)
    cell, z, k = t["cell"][keep].astype(np.int64), t["z"][keep], t["kind"][keep]
    kind[cell[k == surfaces.WATER]] = 2
    kind[cell[k == surfaces.GROUND]] = 1
    np.add.at(count, cell, 1)
    return kind.reshape(128, 128), count.reshape(128, 128), cell, z


def polestar(map_id, box, sub, examples):
    import polestar_ref
    lv = reach.levels(map_id, sub)
    x0, y0, x1, y1 = box
    (ta, tb), (tc, td) = tile_of(x1, y1), tile_of(x0, y0)
    agree = np.zeros((3, 3), np.int64)  # [theirs][ours]: 0 none, 1 ground, 2 water
    levels = {}
    dz = []
    worst = []
    for tx in range(min(ta, tc), max(ta, tc) + 1):
        for ty in range(min(tb, td), max(tb, td) + 1):
            ref = polestar_ref.surfaces_of(map_id, tx, ty)
            cx, cy = corner(tx, ty)
            I, J = np.meshgrid(np.arange(128), np.arange(128), indexing="ij")
            wx, wy = cx - TILE + (I + 0.5) * UNIT, cy - TILE + (J + 0.5) * UNIT
            inside = (wx >= x0) & (wx < x1) & (wy >= y0) & (wy < y1)
            kind, count, cell, z = ours(lv, tx, ty)
            if ref is None:
                tk, tcount, tcell, tz = np.zeros((128, 128), np.uint8), np.zeros((128, 128), np.int32), np.zeros(0, np.int64), np.zeros(0)
            else:
                tk, tcount, tcell, tz = ref
            np.add.at(agree, (tk[inside], kind[inside]), 1)
            both = inside & (tk > 0) & (kind > 0)
            for a, b in zip(tcount[both], count[both]):
                levels[(min(int(a), 4), min(int(b), 4))] = levels.get((min(int(a), 4), min(int(b), 4)), 0) + 1
            # heights: each of their surfaces to our nearest in the cell
            if len(tcell) and len(cell):
                order = np.argsort(cell * surfaces.K + z + surfaces.ZOFF)
                key = (cell * surfaces.K + z + surfaces.ZOFF)[order]
                zs, cs = z[order], cell[order]
                at = np.searchsorted(key, tcell * surfaces.K + tz + surfaces.ZOFF)
                best = np.full(len(tcell), np.inf)
                for off in (-1, 0):
                    j = np.clip(at + off, 0, len(key) - 1)
                    d = np.where(cs[j] == tcell, np.abs(zs[j] - tz), np.inf)
                    best = np.minimum(best, d)
                ok = inside.ravel()[tcell] & np.isfinite(best)
                dz.append(best[ok])
            for name, mask in (("theirs only", inside & (tk == 1) & (kind == 0)), ("ours only", inside & (tk == 0) & (kind == 1))):
                for i, j in zip(*np.nonzero(mask)):
                    worst.append((name, float(wx[i, j]), float(wy[i, j])))
    total = int(agree.sum())
    names = ("none", "ground", "water")
    print("cells %d in the box; theirs down, ours across (none, ground, water):" % total)
    for r in range(3):
        print("  %-6s %s" % (names[r], "  ".join("%8d" % v for v in agree[r])))
    same = int(np.trace(agree))
    g = agree[1, 1] + agree[1, 2] + agree[2, 1] + agree[2, 2]
    print("the same class: %.2f%%; a surface in both or neither: %.2f%%" % (100.0 * same / total, 100.0 * (agree[0, 0] + g) / total))
    print("their ground cells that are ground or water in ours: %.2f%%; ours in theirs: %.2f%%" % (
        100.0 * (agree[1, 1] + agree[1, 2]) / max(agree[1].sum(), 1), 100.0 * (agree[1, 1] + agree[2, 1]) / max(agree[:, 1].sum(), 1)))
    n = sum(levels.values())
    same_levels = sum(v for (a, b), v in levels.items() if a == b)
    print("level counts where both have a surface (%d cells): the same in %.2f%%; (theirs, ours) -> cells: %s" % (
        n, 100.0 * same_levels / max(n, 1), ", ".join("%s %d" % (k, v) for k, v in sorted(levels.items()) if k[0] != k[1])))
    if dz:
        d = np.concatenate(dz)
        print("heights: their %d surfaces to our nearest in the cell: median %.2f yd, 90%% %.2f, 99%% %.2f; within 2 yd %.2f%%" % (
            len(d), np.median(d), np.percentile(d, 90), np.percentile(d, 99), 100.0 * (d <= 2).mean()))
    rng = np.random.default_rng(1)
    for name in ("theirs only", "ours only"):
        pts = [w for w in worst if w[0] == name]
        pick = rng.choice(len(pts), min(examples, len(pts)), replace=False) if pts else []
        print("%s (%d cells), examples: %s" % (name, len(pts), "  ".join("(%.0f, %.0f)" % (pts[i][1], pts[i][2]) for i in pick)))


def walked(map_id, sub):
    import walkedpath
    lv = reach.levels(map_id, sub)
    pts = walkedpath.points(map_id)
    on = off = high = 0
    misses = []
    dzs = []
    for x, y, z, err in pts:
        tx, ty = tile_of(x, y)
        t = lv.get((tx, ty))
        cx, cy = corner(tx, ty)
        I, J = int((x - (cx - TILE)) / UNIT), int((y - (cy - TILE)) / UNIT)
        # the point is known to err yards: any reached level within that many cells
        r = int(np.ceil(err / UNIT))
        found, best = False, np.inf
        for ttx, tty, i, j in _around(tx, ty, I, J, r):
            tt = lv.get((ttx, tty))
            if tt is None:
                continue
            a, b = np.searchsorted(tt["cell"], [i * 128 + j, i * 128 + j + 1])
            for k in range(a, b):
                if tt["reached"][k]:
                    found = True
                    if z is not None:
                        best = min(best, abs(float(tt["z"][k]) - z))
        if found:
            on += 1
            if z is not None:
                dzs.append(best)
        else:
            off += 1
            misses.append((x, y, z))
    total = on + off
    print("%d points walked on map %d: %d (%.2f%%) on a reached level of ours within their own error; %d not" % (total, map_id, on, 100.0 * on / max(total, 1), off))
    if dzs:
        d = np.array(dzs)
        print("the %d with a height: our nearest level there is median %.1f yd off, 90%% %.1f, 99%% %.1f; within 5 yd %.1f%%" % (
            len(d), np.median(d), np.percentile(d, 90), np.percentile(d, 99), 100.0 * (d <= 5).mean()))
    for x, y, z in misses[:20]:
        print("  not on ours: (%.0f, %.0f, %s)" % (x, y, "-" if z is None else "%.0f" % z))


def _around(tx, ty, I, J, r):
    for i in range(I - r, I + r + 1):
        for j in range(J - r, J + r + 1):
            # x grows north: tile ty falls; y grows west: tile tx falls
            yield tx - j // 128, ty - i // 128, i % 128, j % 128


if __name__ == "__main__":
    argv = sys.argv[1:]
    sub = surfaces.SUB
    examples = 8
    if "--sub" in argv:
        sub = int(argv.pop(argv.index("--sub") + 1))
        argv.remove("--sub")
    if "--examples" in argv:
        examples = int(argv.pop(argv.index("--examples") + 1))
        argv.remove("--examples")
    if argv[0] == "polestar" and argv[1] == "zone":
        import gamedata
        a = next(r for r in gamedata.table("UiMapAssignment") if r["UiMapID"] == argv[2])
        polestar(int(a["MapID"]), [float(a["Region_%d" % i]) for i in (0, 1, 3, 4)], sub, examples)
    elif argv[0] == "polestar":
        polestar(int(argv[1]), [float(v) for v in argv[2:6]], sub, examples)
    else:
        walked(int(argv[1]), sub)
