"""The walk between two places, WowCompanion_Travel's T.Walk (Walk.lua), under Lua 5.1 on walking maps made here.

    python tools/test_walk.py        (needs numpy, scipy and lupa: the developers' Python, not -I)

Each case builds tiles by hand (test_walkmaps' Flat), packs them as tools/nav/pack.py does and walks:
  1. open ground: the way is one straight leg, its seconds its length at run speed
  2. a wall with a door: the way goes through the door, within a cell a leg of the straight lines through it
  3. a cliff: down it by its drop, never up it; a 20 yard one is no way at all
  4. deep water: a straight swim at swim speed
  5. two tiles: one straight leg over their edge
  6. many walls at random: the search's cells are Dijkstra's over the same steps and drops (scipy), and each
     leg of the way is in sight (the search's own sight, held again)
  7. slices: a walk stopped after every step gives the way a walk run whole does
  8. heights: a place with a height stands on the surface nearest it, one without on any of its cell
  9. a place on no surface has no way
  10. sight (T.Sight): through a door's line, not through its wall, none from a place on no surface; each leg
     of the ways through random walls in sight
  11. far from the map's middle (negative cells), and back over a tile's edge
"""
import math
import os
import random
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "nav"))
import pack  # noqa: E402
import reach  # noqa: E402
import test_walkmaps as tw  # noqa: E402
from geometry import TILE, UNIT  # noqa: E402

try:
    from lupa import lua51
except ImportError:
    import game  # noqa: F401  (puts this PC's packages on the path)
    from lupa import lua51

RUN, SWIM = 7.0, 4.72
FAILS = []


def check(what, ok):
    if not ok:
        FAILS.append(what)


def at(tx, ty):
    """A tile's least x and y in the world."""
    return (31 - ty) * TILE, (31 - tx) * TILE


def maps(flats):
    """{(tx, ty): Flat} built, joined and packed: (the Lua state with Travel's reader and the maps loaded on
    demand, the joined tiles)."""
    built = {}
    for (tx, ty), f in flats.items():
        x0, y0 = at(tx, ty)
        around = {}
        for (ox, oy), g in flats.items():
            du, dv = ty - oy, tx - ox
            if (du, dv) != (0, 0) and abs(du) <= 1 and abs(dv) <= 1:
                around[du, dv] = g
        built[tx, ty] = tw.build(f, x0, y0, around=around)
    lv, whole, _ = reach.solve(built)
    tiles, head = pack.pack(lv, whole)
    addons = pack.sources(1, tiles, head)
    lua = lua51.LuaRuntime(encoding="latin-1", unpack_returned_tuples=True)
    wrap = lua.eval("function(f) return function(...) return f(...) end end")
    import base64
    import zlib

    def load(name):
        for _, body in addons.get(name, ())[1:]:
            lua.execute(body)
        return name in addons
    lua.execute("WC = { Travel = {} }")
    lua.execute(open(os.path.join(HERE, "..", "addon", "WowCompanion_Travel", "Walk.lua"), encoding="utf-8").read())
    lua.globals().WC.Travel.Game = lua.table(
        Inflate=wrap(lambda s: zlib.decompress(base64.b64decode(s)).decode("latin-1")),
        AddOnExists=wrap(lambda name: name in addons), LoadAddOn=wrap(load), Fight=wrap(lambda: False))
    lua.execute("""
        function walk(from, to, every)
            local job = WC.Travel.Walk(from, to, { run = %r, swim = %r })
            local n = 0
            while not job.Step(function() n = n + 1 return not every or n %% every ~= 0 end) do end
            return job
        end""" % (RUN, SWIM))
    return lua, lv


def sees(lua, a, b, why=False):
    """T.Sight from world point a to b, run whole: True or False (with its reason, why)."""
    ok, reason = lua.eval("""function(a, b)
        local s, why
        repeat s, why = WC.Travel.Sight({ c = 1, x = a[1], y = a[2] }, { c = 1, x = b[1], y = b[2] }, function() return true end) until s ~= nil
        return s, why
    end""")(lua.table_from(a), lua.table_from(b))
    return (ok, reason) if why else ok


def walk(lua, a, b, every=None):
    place = lambda p: lua.table(c=1, x=p[0], y=p[1], z=p[2] if len(p) > 2 else None)
    return lua.eval("walk")(place(a), place(b), every)


def path_of(job):
    return [(p.x, p.y) for p in job.path.values()] if job.path else None


def length(points):
    return sum(math.dist(points[i], points[i + 1]) for i in range(len(points) - 1))


def dijkstra_cells(lv, key, a, b):
    """The fewest cells from world point a's surfaces to b's over the tiles' steps and drops (scipy)."""
    from scipy.sparse import coo_matrix
    from scipy.sparse.csgraph import dijkstra
    keys = sorted(lv)
    base, total = {}, 0
    for k in keys:
        base[k] = total
        total += len(lv[k]["cell"])
    src, dst, w = [], [], []
    for k in keys:
        for kind, (_, a_), (t2, b_) in tw.read_steps(lv, k):
            cost = 1
            if kind == "fall":
                ca, cb = int(lv[k]["cell"][a_]), int(lv[t2]["cell"][b_])
                ga = ((31 - k[1]) * 128 + ca // 128, (31 - k[0]) * 128 + ca % 128)
                gb = ((31 - t2[1]) * 128 + cb // 128, (31 - t2[0]) * 128 + cb % 128)
                cost = abs(ga[0] - gb[0]) + abs(ga[1] - gb[1])
                src.append(base[k] + a_)
                dst.append(base[t2] + b_)
                w.append(cost if cost else 1e-9)
            else:
                src += [base[k] + a_, base[t2] + b_]
                dst += [base[t2] + b_, base[k] + a_]
                w += [1, 1]
    graph = coo_matrix((w, (src, dst)), shape=(total, total)).tocsr()

    def rows(p):
        cs = TILE / 128
        gx, gy = math.floor(p[0] / cs), math.floor(p[1] / cs)  # as Walk.lua: floor(x / CS)
        tk = (31 - gy // 128, 31 - gx // 128)
        cell = (gx % 128) * 128 + gy % 128
        lo, hi = np.searchsorted(lv[tk]["cell"], [cell, cell + 1])
        return [base[tk] + r for r in range(lo, hi)]
    ra, rb = rows(a), rows(b)
    if not ra or not rb:
        return None
    dist = dijkstra(graph, directed=True, indices=ra, min_only=True)
    best = min(dist[r] for r in rb)
    return None if math.isinf(best) else round(best)


def main():
    cs = TILE / 128
    # 1 and 7
    lua, lv = maps({(31, 31): tw.Flat(lambda x, y: 3.0)})
    a, b = (100.0, 100.0), (400.0, 300.0)
    job = walk(lua, a, b)
    check("open ground: one straight leg at run speed",
          path_of(job) == [a, b] and abs(job.seconds - math.dist(a, b) / RUN) < 1e-6)
    sliced = walk(lua, a, b, every=2)
    check("slices: a walk stopped at every step is the walk run whole", path_of(sliced) == path_of(job) and sliced.seconds == job.seconds)
    near = walk(lua, (100.0, 100.0), (101.0, 101.5))
    check("one cell: straight", near.seconds is not None and abs(near.seconds - math.dist((100, 100), (101, 101.5)) / RUN) < 1e-6)

    # 2: a wall at x = 300.3 with a door from y = 250 to 253
    door = tw.Flat().quad((300.3, -5, 0), (300.3, 250, 0), (300.3, 250, 5), (300.3, -5, 5)).quad((300.3, 253, 0), (300.3, TILE + 5, 0), (300.3, TILE + 5, 5), (300.3, 253, 5))
    lua, lv = maps({(31, 31): door})
    a, b = (200.0, 100.0), (400.0, 100.0)
    job = walk(lua, a, b)
    p = path_of(job)
    through = math.dist(a, (300.3, 251.5)) + math.dist((300.3, 251.5), b)
    check("a door: the way goes through it", p is not None and any(abs(y - 251.5) < 3 for x, y in p[1:-1]))
    check("a door: its seconds those of the straight lines through it, to within a cell a leg",
          job.seconds is not None and through - 2 * cs <= job.seconds * RUN <= through + 2 * cs and abs(length(p) - job.seconds * RUN) < 1e-6)
    check("a door: the search's cells are Dijkstra's", job.cells == dijkstra_cells(lv, (31, 31), a, b))
    check("sight: through the door's line, not through its wall",
          sees(lua, (200.0, 251.5), (400.0, 251.5)) is True and sees(lua, (200.0, 100.0), (400.0, 100.0)) is False)

    # 3: a cliff along x = 200: 12 yards (a drop) and 20 (none)
    for high, down in ((12.0, True), (20.0, False)):
        lua, lv = maps({(31, 31): tw.Flat(lambda x, y, h=high: h if x > 200.01 else 0.0)})
        top, foot = (300.0, 100.0), (100.0, 100.0)
        d1, u1 = walk(lua, top, foot), walk(lua, foot, top)
        check("a %d yard cliff: %s" % (high, "down by its drop, never up" if down else "no way down or up"),
              (d1.seconds is not None) == down and u1.seconds is None and u1.path is None)
        if down:
            p = path_of(d1)
            drops = [q.drop for q in d1.path.values()]
            check("a cliff: a corner reached by the drop, its cells at run speed with the legs'",
                  any(drops) and abs(length(p) - d1.seconds * RUN) < 1e-6)

    # 4: deep water
    lua, lv = maps({(31, 31): tw.Flat(lambda x, y: -10.0).water(0.0)})
    a, b = (100.0, 100.0), (300.0, 200.0)
    job = walk(lua, a, b)
    check("deep water: a straight swim at swim speed", path_of(job) == [a, b] and abs(job.seconds - math.dist(a, b) / SWIM) < 1e-6)

    # 5: two tiles, the walk over their edge (tile 30, 31 lies north: x from TILE)
    lua, lv = maps({(31, 31): tw.Flat(lambda x, y: 1.0), (31, 30): tw.Flat(lambda x, y: 1.0, TILE, 0.0)})
    a, b = (400.0, 100.0), (TILE + 100.0, 250.0)
    job = walk(lua, a, b)
    check("two tiles: one straight leg over their edge", path_of(job) == [a, b] and abs(job.seconds - math.dist(a, b) / RUN) < 1e-6)

    # 6: walls at random: cells are Dijkstra's, legs in sight
    rnd = random.Random(5)
    for trial in range(3):
        f = tw.Flat(lambda x, y: 0.0)
        for _ in range(25):
            x, y = rnd.uniform(20, TILE - 20), rnd.uniform(20, TILE - 20)
            ang = rnd.uniform(0, math.pi)
            L = rnd.uniform(20, 120)
            dx, dy = math.cos(ang) * L / 2, math.sin(ang) * L / 2
            f.quad((x - dx, y - dy, -1), (x + dx, y + dy, -1), (x + dx, y + dy, 6), (x - dx, y - dy, 6))
        lua, lv = maps({(31, 31): f})
        for _ in range(6):
            a = (rnd.uniform(10, TILE - 10), rnd.uniform(10, TILE - 10))
            b = (rnd.uniform(10, TILE - 10), rnd.uniform(10, TILE - 10))
            job = walk(lua, a, b)
            want = dijkstra_cells(lv, (31, 31), a, b)
            check("walls %d: the search's cells are Dijkstra's (%s, %s)" % (trial, job.cells, want), job.cells == want)
            if job.seconds is not None:
                p = path_of(job)
                check("walls %d: each leg in sight" % trial, all(sees(lua, p[i], p[i + 1]) for i in range(len(p) - 1)))
                check("walls %d: a way no shorter than the straight line, its seconds its legs'" % trial,
                      length(p) >= math.dist(a, b) - 1e-6 and abs(length(p) - job.seconds * RUN) < 1e-6)
                check("walls %d: no longer than its cells' walk" % trial, job.seconds * RUN <= (job.cells + 2) * cs)

    # 8: a floor 20 yards up (no drop off it) over ground
    deck = tw.Flat(lambda x, y: 0.0).quad((100, 100, 20), (140, 100, 20), (140, 140, 20), (100, 140, 20))
    lua, lv = maps({(31, 31): deck})
    mid, away = (120.0, 120.0), (300.0, 300.0)
    check("heights: from the ground under the floor, a way", walk(lua, mid + (0.0,), away).seconds is not None)
    check("heights: from the floor, none (nothing leads down)", walk(lua, mid + (20.0,), away).seconds is None)
    check("heights: without one, from whichever surface of the cell", walk(lua, mid, away).seconds is not None)

    # 9: a hole
    t = tw.Flat()
    t.holes[3, 5] = True
    lua, lv = maps({(31, 31): t})
    hole = ((127 - 3 + 0.5) * UNIT, (127 - 5 + 0.5) * UNIT)
    check("a place on no surface: no way", walk(lua, hole, (100.0, 100.0)).seconds is None)
    check("sight: none from a place on no surface", sees(lua, hole, (100.0, 100.0), why=True) == (False, "nowhere"))

    # 11: tiles far south and east of the map's middle, their cells negative; a walk over their edge both ways
    x0, y0 = at(33, 33)
    lua, lv = maps({(33, 33): tw.Flat(lambda x, y: 1.0, x0, y0), (33, 32): tw.Flat(lambda x, y: 1.0, x0 + TILE, y0)})
    a, b = (x0 + 400.0, y0 + 100.0), (x0 + TILE + 100.0, y0 + 250.0)
    for u, v in ((a, b), (b, a)):
        job = walk(lua, u, v)
        check("negative cells: one straight leg over a tile's edge, %s" % ("north" if u == a else "south"),
              path_of(job) == [u, v] and abs(job.seconds - math.dist(u, v) / RUN) < 1e-6)

    for f in FAILS:
        print("FAILED: " + f)
    print("walk: %s" % ("ok" if not FAILS else "%d problems" % len(FAILS)))
    sys.exit(1 if FAILS else 0)


if __name__ == "__main__":
    main()
