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
  12. the furthest point of a leg in sight (T.Furthest) from places at random among walls: in sight itself
     (T.Sight to it), the cells' corner it names on the line to it; among walls along the cells' own edges
     (every cell one surface, so what stops a line stops every line over that edge) no point of the leg
     sampled past it is in sight
  13. the arrow followed (addon/WowCompanion_Nav/Arrow.lua itself on test_arrow's stand-in of the game, over
     the real planner, T.Walk, T.Sight and T.Furthest): a player who walks at the point of the way in sight,
     through a door and among walls at random, is planned for once, arrives, and at every step the needle is
     turned along the line to that point, its yards never grow, and while that point stays where it was the
     needle's does; among walls along the cells' edges no point of the leg past it is in sight at any step
     (so the needle never waits at a corner of the way for the next to come in sight: the point slides)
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


def maps(flats, lua=None):
    """{(tx, ty): Flat} built, joined and packed: (the Lua state with Travel's reader and the maps loaded on
    demand, the joined tiles). lua: a state that holds WC.Travel already (the reader joins it)."""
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
    if lua is None:
        lua = lua51.LuaRuntime(encoding="latin-1", unpack_returned_tuples=True)
        lua.execute("WC = { Travel = {} }")
    wrap = lua.eval("function(f) return function(...) return f(...) end end")
    import base64
    import zlib

    def load(name):
        for _, body in addons.get(name, ())[1:]:
            lua.execute(body)
        return name in addons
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


def furthest(lua, a, p, q):
    """T.Furthest from world point a along the leg from p to q (a path's points), run whole: (t, x, y) or False."""
    return lua.eval("""function(a, p, q)
        local t, x, y
        repeat t, x, y = WC.Travel.Furthest({ c = 1, x = a[1], y = a[2] }, p, q, function() return true end) until t ~= nil
        return t, x, y
    end""")(lua.table_from(a), p, q)


def furthest_held(lua, rnd, job, a, what, exact):
    """From places near a, the furthest point in sight of each leg of the walk job's path, held (exact: none
    past it in sight)."""
    cs = TILE / 128
    pts = list(job.path.values())
    for k in range(len(pts) - 1):
        if pts[k + 1].drop:
            continue
        for _ in range(3):
            e = (a[0] + rnd.uniform(-12, 12), a[1] + rnd.uniform(-12, 12))
            t, vx, vy = furthest(lua, e, pts[k], pts[k + 1])
            point = lambda u: (pts[k].x + (pts[k + 1].x - pts[k].x) * u, pts[k].y + (pts[k + 1].y - pts[k].y) * u)
            if t is False:
                if exact:
                    check("%s: no point of a leg in sight, yet one is" % what, not any(sees(lua, e, point(i / 40)) for i in range(41)))
                continue
            h = point(t)
            # (a point that is itself a cells' corner is in no one cell for T.Sight to end in: the arrow
            # followed holds those)
            if vx is None or math.dist(h, (vx, vy)) > 1e-6:
                check("%s: the furthest point of a leg in sight is in sight" % what, sees(lua, e, h))
            if vx is not None:
                cross = (vx - e[0]) * (h[1] - e[1]) - (vy - e[1]) * (h[0] - e[0])
                check("%s: the corner the sight turns about on the line to the point, a cells' corner" % what,
                      abs(cross) < 1e-6 * max(1.0, math.dist(e, h)) and abs(vx / cs - round(vx / cs)) < 1e-9 and abs(vy / cs - round(vy / cs)) < 1e-9)
            if exact:
                past = [u for u in (t + (1 - t) * i / 40 for i in range(1, 41)) if u > t and sees(lua, e, point(u))]
                check("%s: a point of the leg past the furthest in sight (%s past %s, from %s)" % (what, past[:1], t, e), not past)


def follow(flats, a, b, what, step=0.5, exact=False):
    """The arrow itself aimed at b for a player at a, who then walks at the point of the way in sight."""
    import test_arrow
    lua = lua51.LuaRuntime(encoding="latin-1", unpack_returned_tuples=True)
    test_arrow.game(lua)
    travel = os.path.join(HERE, "..", "addon", "WowCompanion_Travel")
    for f in ("TravelData.lua", "Travel.lua", "Plan.lua"):
        lua.execute(open(os.path.join(travel, f), encoding="utf-8").read())
    maps(flats, lua)
    lua.execute("local plan = WC.Travel.Plan PLANS = 0 function WC.Travel.Plan(...) PLANS = PLANS + 1 return plan(...) end")
    lua.execute(open(os.path.join(HERE, "..", "addon", "WowCompanion_Nav", "Arrow.lua"), encoding="utf-8").read())
    G = lua.globals()
    G.Maps[3000] = lua.table_from({"cont": 1, "north0": b[0], "west0": b[1], "name": "There"})
    P, frame, words = G.Player, G.ARROW_FRAME, [w for w in G.Made.values() if w.kind == "FontString"][0]
    P.north, P.west, P.cont, P.speed = a[0], a[1], 1, 0

    def frames(n=1):
        for _ in range(n):
            frame.OnUpdate(frame, 0.016)
            G.RunJobs()

    def state():
        lines = G.ROUTES[len(G.ROUTES)].lines if len(G.ROUTES) else None
        at = tuple(lua.eval("{ WC.Arrow.At() }").values())[1:]
        return at, lines and (lines[1].pts[1].x, lines[1].pts[1].y), int(str(words.text).split(" ")[0])

    def turn(u, v):
        return abs(math.atan2(u[0] * v[1] - u[1] * v[0], u[0] * v[0] + u[1] * v[1]))
    G.PROVIDED.aim(3000, 0, 0, "there")
    frames(4)
    at, hit, yards = state()
    if not hit:
        check("%s: a way drawn" % what, False)
        return
    pos = a
    P.speed = 7
    for _ in range(int(yards / step) + 10):
        d = math.dist(pos, hit)
        if hit == b and d < 1e-9:
            break
        move = min(step, d)
        new = (pos[0] + (hit[0] - pos[0]) / d * move, pos[1] + (hit[1] - pos[1]) / d * move)
        P.north, P.west = new
        frames()
        at2, hit2, yards2 = state()
        if at2 != new and hit2 != new and turn((at2[0] - new[0], at2[1] - new[1]), (hit2[0] - new[0], hit2[1] - new[1])) > 1e-6:
            check("%s: the needle along the line to the point in sight (at %s)" % (what, new), False)
        if yards2 > yards:
            check("%s: the yards never grow (%d then %d at %s)" % (what, yards, yards2, new), False)
        if math.dist(hit, hit2) < 1e-6 and math.dist(at, at2) > 1e-6:
            check("%s: the point in sight where it was, the needle's point moved %.1f yd (at %s)" % (what, math.dist(at, at2), new), False)
        if exact:
            pts = G.ROUTES[len(G.ROUTES)].lines[1].pts
            if len(pts) > 1:
                past = [i for i in range(1, 21) if sees(lua, new, (hit2[0] + (pts[2].x - hit2[0]) * i / 20, hit2[1] + (pts[2].y - hit2[1]) * i / 20))]
                if past and math.dist(hit2, (pts[2].x, pts[2].y)) > 1e-6:
                    check("%s: a point of the leg past the needle's in sight (at %s)" % (what, new), False)
        pos, at, hit, yards = new, at2, hit2, yards2
    check("%s: arrives (%.1f yd short)" % (what, math.dist(pos, b)), math.dist(pos, b) < 1e-6)
    check("%s: planned once (%d)" % (what, G.PLANS), G.PLANS == 1)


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
    follow({(31, 31): door}, a, b, "the arrow through a door")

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
            # from the drop's top cell to its landing's: the drop's seconds its stretch's, never under the straight line's
            over = walk(lua, (203.0, 102.0), (196.5, 103.0))
            check("a cliff: a drop between the places themselves takes its stretch at run speed (%s s)" % over.seconds,
                  over.seconds is not None and abs(over.seconds * RUN - math.dist((203.0, 102.0), (196.5, 103.0))) < 1e-6)
            end = list(walk(lua, top, (198.0, 100.0)).path.values())[-1]
            check("a cliff: a way that ends where its drop lands says so of its end", end.drop is True and (end.x, end.y) == (198.0, 100.0))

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
                furthest_held(lua, rnd, job, a, "walls %d" % trial, False)
        for _ in range(2):
            a = (rnd.uniform(10, TILE - 10), rnd.uniform(10, TILE - 10))
            b = (rnd.uniform(10, TILE - 10), rnd.uniform(10, TILE - 10))
            if walk(lua, a, b).seconds is not None:
                follow({(31, 31): f}, a, b, "the arrow among walls %d" % trial)
    # 12 and 13: walls along the cells' own edges: every cell one surface
    f = tw.Flat(lambda x, y: 0.0)
    for _ in range(60):
        i, j, n = rnd.randrange(8, 120), rnd.randrange(8, 120), rnd.randrange(2, 9)
        if rnd.random() < 0.5:
            f.quad((i * cs, j * cs, -1), (i * cs, (j + n) * cs, -1), (i * cs, (j + n) * cs, 6), (i * cs, j * cs, 6))
        else:
            f.quad((j * cs, i * cs, -1), ((j + n) * cs, i * cs, -1), ((j + n) * cs, i * cs, 6), (j * cs, i * cs, 6))
    lua, lv = maps({(31, 31): f})
    check("edge walls: every cell one surface", len(np.unique(lv[31, 31]["cell"])) == len(lv[31, 31]["cell"]))
    followed = 0
    for _ in range(12):
        a = (rnd.uniform(40, TILE - 40), rnd.uniform(40, TILE - 40))
        b = (rnd.uniform(40, TILE - 40), rnd.uniform(40, TILE - 40))
        job = walk(lua, a, b)
        if job.seconds is not None:
            furthest_held(lua, rnd, job, a, "edge walls", True)
            if followed < 3 and len(list(job.path.values())) > 2:
                followed += 1
                follow({(31, 31): f}, a, b, "the arrow among edge walls", exact=True)
    check("edge walls: three ways with corners followed (%d)" % followed, followed == 3)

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
