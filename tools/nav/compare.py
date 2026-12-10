"""Our walking maps measured: against Polestar's, cell by cell, and against the ground the player walked.

    python tools/guard.py tools/nav/compare.py polestar <map id> <x0> <y0> <x1> <y1> [--examples N]
    python tools/guard.py tools/nav/compare.py polestar zone <uiMapID> [--examples N] [--walked-to]
        every cell of the world box (yards; UnitPosition's frame; a zone map's own box, UiMapAssignment):
        ground or not in each, how many floors each counts, and the heights apart, with examples of
        the disagreements as world points; ours is what a walk from a fixed place reaches, drops
        included (--walked-to: without what only a drop reaches)
    python tools/guard.py tools/nav/compare.py walked <map id>
        every point of Harvest's journal on the map (on foot, with its height when it has one):
        whether a surface is under it, in ours and in Polestar's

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


FLOOR = 2.0  # yards: a cell's surfaces closer than this are one floor (Walk.lua's FLOOR)


def floors(cell, z):
    """(cell, z) sorted by cell then height: whether each starts a floor of its cell."""
    new = np.ones(len(cell), bool)
    new[1:] = (cell[1:] != cell[:-1]) | (z[1:] - z[:-1] > FLOOR)
    return new


def ours(lv, tx, ty, need=reach.DROP):
    """A tile of ours as Travel's T.GroundRead says it: kind (128,128), count of floors (128,128), and the
    surfaces' (cell, z); only what is reached at least as need says (0: everything)."""
    t = lv.get((tx, ty))
    kind = np.zeros(128 * 128, np.uint8)
    count = np.zeros(128 * 128, np.int32)
    if t is None:
        return kind.reshape(128, 128), count.reshape(128, 128), np.zeros(0, np.int64), np.zeros(0)
    keep = t["reach"] >= need
    cell, z, k = t["cell"][keep].astype(np.int64), t["z"][keep], t["kind"][keep]
    kind[cell[k == surfaces.WATER]] = 2
    kind[cell[k == surfaces.GROUND]] = 1
    np.add.at(count, cell[floors(cell, z)], 1)
    return kind.reshape(128, 128), count.reshape(128, 128), cell, z


def theirs(map_id, tx, ty):
    """Polestar's tile the same way: its surfaces of a cell within FLOOR of each other one floor."""
    import polestar_ref
    ref = polestar_ref.surfaces_of(map_id, tx, ty)
    if ref is None:
        return np.zeros((128, 128), np.uint8), np.zeros((128, 128), np.int32), np.zeros(0, np.int64), np.zeros(0)
    kind, _, cell, z = ref
    order = np.lexsort((z, cell))
    cell, z = cell[order], z[order]
    new = floors(cell, z)
    count = np.zeros(128 * 128, np.int32)
    np.add.at(count, cell[new], 1)
    return kind, count.reshape(128, 128), cell, z


def polestar(map_id, box, sub, examples, need):
    lv, _ = reach.joined(map_id, sub)
    x0, y0, x1, y1 = box
    (ta, tb), (tc, td) = tile_of(x1, y1), tile_of(x0, y0)
    agree = np.zeros((3, 3), np.int64)  # [theirs][ours]: 0 none, 1 ground, 2 water
    floor_counts = {}
    dz = []
    worst = []
    why = {"ours has a surface there that no walk from a fixed place reaches": 0, "ours has none: the terrain is steeper than the game walks": 0,
           "ours has none: something else": 0}
    for tx in range(min(ta, tc), max(ta, tc) + 1):
        for ty in range(min(tb, td), max(tb, td) + 1):
            cx, cy = corner(tx, ty)
            I, J = np.meshgrid(np.arange(128), np.arange(128), indexing="ij")
            wx, wy = cx - TILE + (I + 0.5) * UNIT, cy - TILE + (J + 0.5) * UNIT
            inside = (wx >= x0) & (wx < x1) & (wy >= y0) & (wy < y1)
            kind, count, cell, z = ours(lv, tx, ty, need)
            tk, tcount, tcell, tz = theirs(map_id, tx, ty)
            np.add.at(agree, (tk[inside], kind[inside]), 1)
            both = inside & (tk > 0) & (kind > 0)
            for a, b in zip(tcount[both], count[both]):
                floor_counts[(min(int(a), 4), min(int(b), 4))] = floor_counts.get((min(int(a), 4), min(int(b), 4)), 0) + 1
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
            only = inside & (tk == 1) & (kind == 0)
            if only.any():
                any_kind = ours(lv, tx, ty, 0)[0]
                why["ours has a surface there that no walk from a fixed place reaches"] += int((only & (any_kind > 0)).sum())
                import build
                tile = build.tile(map_id, tx, ty)
                walk = surfaces.terrain(tile.quads, sub)[1] if tile else np.ones((128 * sub, 128 * sub), bool)
                steep = walk.reshape(128, sub, 128, sub).mean((1, 3)) < 0.5
                why["ours has none: the terrain is steeper than the game walks"] += int((only & (any_kind == 0) & steep).sum())
                why["ours has none: something else"] += int((only & (any_kind == 0) & ~steep).sum())
            for name, mask in (("theirs only", only), ("ours only", inside & (tk == 0) & (kind == 1))):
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
    n = sum(floor_counts.values())
    same_floors = sum(v for (a, b), v in floor_counts.items() if a == b)
    print("floor counts where both have a surface (%d cells): the same in %.2f%%; (theirs, ours) -> cells: %s" % (
        n, 100.0 * same_floors / max(n, 1), ", ".join("%s %d" % (k, v) for k, v in sorted(floor_counts.items()) if k[0] != k[1])))
    if dz:
        d = np.concatenate(dz)
        print("heights: their %d surfaces to our nearest in the cell: median %.2f yd, 90%% %.2f, 99%% %.2f; within 2 yd %.2f%%" % (
            len(d), np.median(d), np.percentile(d, 90), np.percentile(d, 99), 100.0 * (d <= 2).mean()))
    print("their ground that is not ours: " + "; ".join("%s %d" % e for e in why.items()))
    rng = np.random.default_rng(1)
    for name in ("theirs only", "ours only"):
        pts = [w for w in worst if w[0] == name]
        pick = rng.choice(len(pts), min(examples, len(pts)), replace=False) if pts else []
        print("%s (%d cells), examples: %s" % (name, len(pts), "  ".join("(%.0f, %.0f)" % (pts[i][1], pts[i][2]) for i in pick)))


def walked(map_id, sub):
    import walkedpath
    lv, _ = reach.joined(map_id, sub)
    pts = walkedpath.points(map_id)
    cache = {}

    def tile(who, tx, ty):
        if (who, tx, ty) not in cache:
            if who == "theirs":
                _, _, cell, z = theirs(map_id, tx, ty)
            else:
                _, _, cell, z = ours(lv, tx, ty, {"ours": reach.DROP, "ours, walked to only": reach.WALK}[who])
            order = np.lexsort((z, cell))
            cache[who, tx, ty] = (cell[order], z[order])
        return cache[who, tx, ty]

    print("%d points walked on map %d (each known to its own error: the journal keeps thousandths of a zone map):" % (len(pts), map_id))
    for who in ("ours", "ours, walked to only", "theirs"):
        on, misses, dzs = 0, [], []
        for x, y, z, err in pts:
            tx, ty = tile_of(x, y)
            cx, cy = corner(tx, ty)
            I, J = int((x - (cx - TILE)) / UNIT), int((y - (cy - TILE)) / UNIT)
            r = int(np.ceil(err / UNIT))
            found, best = False, np.inf
            for ttx, tty, i, j in _around(tx, ty, I, J, r):
                cell, zs = tile(who, ttx, tty)
                a, b = np.searchsorted(cell, [i * 128 + j, i * 128 + j + 1])
                if b > a:
                    found = True
                    if z is not None:
                        best = min(best, float(np.abs(zs[a:b] - z).min()))
            if found:
                on += 1
                if z is not None:
                    dzs.append(best)
            else:
                misses.append((x, y, z))
        d = np.array(dzs)
        print("  %-22s %d (%.2f%%) on a surface, %d not; the %d with a height: nearest surface median %.1f yd off, 90%% %.1f, 99%% %.1f, within 5 yd %.1f%%" % (
            who + ":", on, 100.0 * on / max(len(pts), 1), len(misses), len(d), np.median(d), np.percentile(d, 90), np.percentile(d, 99), 100.0 * (d <= 5).mean()))
        print("    not on it: " + "  ".join("(%.0f, %.0f)" % (x, y) for x, y, z in misses[:14]))


def _around(tx, ty, I, J, r):
    for i in range(I - r, I + r + 1):
        for j in range(J - r, J + r + 1):
            # x grows north: tile ty falls; y grows west: tile tx falls
            yield tx - j // 128, ty - i // 128, i % 128, j % 128


if __name__ == "__main__":
    argv = sys.argv[1:]
    sub, examples, need = surfaces.SUB, 8, reach.DROP
    if "--sub" in argv:
        sub = int(argv.pop(argv.index("--sub") + 1))
        argv.remove("--sub")
    if "--examples" in argv:
        examples = int(argv.pop(argv.index("--examples") + 1))
        argv.remove("--examples")
    if "--walked-to" in argv:
        need = reach.WALK
        argv.remove("--walked-to")
    if argv[0] == "polestar" and argv[1] == "zone":
        import gamedata
        a = next(r for r in gamedata.table("UiMapAssignment") if r["UiMapID"] == argv[2])
        polestar(int(a["MapID"]), [float(a["Region_%d" % i]) for i in (0, 1, 3, 4)], sub, examples, need)
    elif argv[0] == "polestar":
        polestar(int(argv[1]), [float(v) for v in argv[2:6]], sub, examples, need)
    else:
        walked(int(argv[1]), sub)
