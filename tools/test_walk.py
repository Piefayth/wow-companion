"""The walk between two places, WowCompanion_Travel's T.Walk (Walk.lua), under Lua 5.1 on walking meshes baked here
(tools/test_walkmaps.py's scenes) and on the shipped maps.

    python tools/guard.py tools/test_walk.py [--walks]       (needs numpy, scipy, lupa and MSVC; --walks: only the 41 walks)

What the mesh guarantees, held on scenes:
  1. open ground: the way is one straight leg, its seconds its length at run speed
  2. a wall with a door: the way goes through the door, no leg into the wall further than the mesh's error (Recast's
     contour simplification, MAX_ERR cells, and the cell any solid it touches fills)
  3. Prefer a ramp both ways. Without it, only a verified one-way descent works.
  4. deep water: a straight swim at swim speed
  5. two ADTs: a walk over their seam (its certificate, seconds over the straight line's, printed: the corridor is the one
     the crossing points found, and the funnel straightens within it)
  6. the search: its seconds are those of Dijkstra's search here over the same graph (crossing points every 8 yd
     of each portal and seam, drops' takeoffs and landings, each point to every point of each polygon it is in at
     the polygon's speed), on walls, ponds and ledges at random; the way's seconds no more than the search's, and
     never under the places' straight line at the faster speed (the planner's bound)
  7. slices: a walk stopped after every unit gives the way a walk run whole does
  8. heights: a place with a height stands on the floor nearest it (a bridge's deck or the water under it)
  9. an off-mesh projection never starts a walk, even inside the recovery radius
  10. a lake: at run 14 and swim 4.72 the way goes round it, at equal speeds straight across; the shore crossing
     slid to where the two speeds' seconds are least
  11. a goal no walk or drop from the start reaches: no way, found before any point is expanded
  12. no unit of work without an asking of more(): the Lua VM's instructions between two askings (or a call's start
     or end and the nearest) at most WORK, on a scene of walls; one load or inflate at most between two
  13. the arrow followed (addon/WowCompanion_Nav/Arrow.lua on test_arrow's stand-in of the game, over the real planner,
     T.Walk, T.Locate and T.Steer) through a thick wall's door at mount speed, 60 frames a second: one plan, a
     direction every frame once shown, never backwards (more than 90 degrees from the way to the aim's next
     corner) and never a straight line from where the player stands into the wall's inside further than the mesh's
     error; the words' yards never grow; arrived
  14. the 41 walks (S:\\wc-think\\navmesh-proto\\today.json: Silithus to Cenarion Hold and compare.py's seed 2) on the
     shipped Kalimdor mesh: each finishes but the known model disagreements (KNOWN), no slower than today's maps but
     those listed in SLOWER, with the walk's certificate (seconds over the straight line at run speed) printed
  15. sight (T.Sight, Detour's raycast): a wall's door seen through, the wall and a ledge's drop not; each of a walk's
     legs in sight from just past its start; walked from its start to anywhere before the wall, the needle (T.Steer, the
     corridor moved along) at a corner in sight
"""
import heapq
import json
import math
import multiprocessing
import os
import random
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "nav"))
import guard
import work_budget
import harness_walk as tw
from harness_walk import game  # noqa: E402  (imports guard)
import bake  # noqa: E402
import luagame  # noqa: E402
import mesh  # noqa: E402
import pack  # noqa: E402
import places  # noqa: E402
from geometry import TILE, WATER  # noqa: E402

RUN, SWIM = 7.0, 4.72
CROSS, OFF = 8.0, 3.0
WORK = 100000  # Lua VM instructions between two askings of more()
WALKS = r"S:\wc-think\navmesh-proto\today.json"
KNOWN = {9, 18}  # the walks whose way today's maps and the mesh disagree on (docs/proposals/navmesh.md)
# the walks the mesh may find slower than today's maps, and why
SLOWER = {17: "59.6 s against 59.2: crossing points every CROSS yards of a portal, not its every point"}
check = tw.check
problems = tw.problems


def lua_for(M):
    tiles, head = pack.pack(M)
    lua, _ = tw.lua_maps({1: (tiles, head)})
    return lua


WALK = r"""
return function(ax, ay, az, bx, by, bz, run, swim, budget)
	local job = WC.Travel.Walk({ c = 1, x = ax, y = ay, z = az }, { c = 1, x = bx, y = by, z = bz }, { run = run, swim = swim })
	local steps = 0
	while true do
		local left = budget
		local done = job.Step(budget and function() left = left - 1 return left > 0 end or nil)
		steps = steps + 1
		if done then break end
	end
	local pts = {}
	for i, p in ipairs(job.path or {}) do pts[i] = { p.x, p.y, p.drop and 1 or 0, p.swim or 0 } end
	return job.seconds, job.searched, job.expanded, job.reason, pts, steps
end
"""


def walk(lua, a, b, run=RUN, swim=SWIM, budget=None):
    f = lua.execute(WALK)
    sec, searched, expanded, reason, pts, steps = f(a[0], a[1], a[2] if len(a) > 2 else None, b[0], b[1],
                                                    b[2] if len(b) > 2 else None, run, swim, budget)
    pts = [tuple(p.values()) for p in pts.values()] if pts else []
    return dict(seconds=sec, searched=searched, expanded=expanded, reason=reason, pts=pts, steps=steps)


def straight(p, q):
    return math.hypot(q[0] - p[0], q[1] - p[1])


def length(pts):
    return sum(straight(pts[i - 1], pts[i]) for i in range(1, len(pts)))


def crosses(p, q, a, b):
    """Whether segment p-q crosses segment a-b (2D, strictly)."""
    def o(u, v, w):
        return (v[0] - u[0]) * (w[1] - u[1]) - (v[1] - u[1]) * (w[0] - u[0])
    return o(p, q, a) * o(p, q, b) < 0 and o(a, b, p) * o(a, b, q) < 0


# -- the reference: Dijkstra over the same graph -------------------------------------------------------------------

def reference(M, a, b, run=RUN, swim=SWIM):
    """The fastest way's seconds over the crossing points, as Walk.lua's search graph has it (its header)."""
    W = {}

    def world(k, vx, vz):
        A = M.adts[k]
        return A.x0 + vz * mesh.CS, A.y0 + vx * mesh.CS

    def speed(k, p):
        return swim if M.adts[k].area[p] == bake.A_WATER else run

    def points(k, p):
        """Every point of polygon p of ADT k: [(node key, x, y)] and its drops [(takeoff key, x, y, landing)]."""
        if (k, p) in W:
            return W[k, p]
        A = M.adts[k]
        out = []
        n = A.count[p]

        def cross(key, ax, ay, bx, by):
            m = max(1, math.ceil(math.hypot(bx - ax, by - ay) / CROSS))
            for c in range(m):
                f = (c + 0.5) / m
                out.append((key + (c,), ax + (bx - ax) * f, ay + (by - ay) * f))

        for j in range(n):
            va, vb = A.edge(p, j)
            q = A.nei[p, j]
            if q >= 0:
                lo, hi = (va, vb) if p < q else (vb, va)
                ax, ay = world(k, lo[0], lo[2])
                bx, by = world(k, hi[0], hi[2])
                cross(("e", k, min(p, q), max(p, q), tuple(lo), tuple(hi)), ax, ay, bx, by)
        for (sk, ax_), rows in M.seams.items():
            nk = (sk[0] - 1, sk[1]) if ax_ == 0 else (sk[0], sk[1] - 1)
            for i, j, q, r, lo, hi in rows:
                if (sk == k and i == p) or (nk == k and q == p):
                    A0 = M.adts[sk]
                    if ax_ == 0:
                        ax, ay = A0.x0 + lo * mesh.CS, A0.y0 + mesh.CELLS * mesh.CS
                        bx, by = A0.x0 + hi * mesh.CS, ay
                    else:
                        ax, ay = A0.x0 + mesh.CELLS * mesh.CS, A0.y0 + lo * mesh.CS
                        bx, by = ax, A0.y0 + hi * mesh.CS
                    cross(("s", sk, ax_, i, j, q, r, lo, hi), ax, ay, bx, by)
        drops = []
        if A.area[p] == bake.A_GROUND:
            ki = M.index[k]
            for row in M.drops[(M.drops[:, 0] == ki) & (M.drops[:, 1] == p)]:
                _, _, edge, slot, _, li, lpoly, lx, lz = row
                tx, tz = pack.takeoff(A.verts, A.poly, p, int(edge), int(slot))
                lk = M.keys[int(li)]
                cx = math.floor(lx) + (k[0] - lk[0]) * mesh.CELLS
                cz = math.floor(lz) + (k[1] - lk[1]) * mesh.CELLS
                cx, cz = math.floor(tx) + (cx - math.floor(tx)) + 0.5, math.floor(tz) + (cz - math.floor(tz)) + 0.5
                X, Y = world(k, tx, tz)
                LX, LY = world(k, cx, cz)
                drops.append((("t", k, p, tuple(row)), X, Y, (lk, int(lpoly), LX, LY)))
        W[k, p] = (out, drops)
        return W[k, p]

    starts = stand(M, a)
    goals = {(k, p): (x, y) for k, p, x, y in stand(M, b)}
    if not starts or not goals:
        return None
    dist, heap, seen = {}, [], set()
    where = {}
    for k, p, x, y in starts:
        key = ("start", k, p)
        dist[key] = straight(a, (x, y)) / run
        where[key] = (x, y, [(k, p)])
        heapq.heappush(heap, (dist[key], key))
    while heap:
        d, key = heapq.heappop(heap)
        if key in seen:
            continue
        seen.add(key)
        if key == "goal":
            return d
        x, y, polys = where[key]
        succ = []
        if key[0] == "t":
            lk, lq, LX, LY = drop_of[key]
            succ.append((("l",) + key[1:], LX, LY, [(lk, lq)], straight((x, y), (LX, LY)) / run))
        else:
            for k, p in polys:
                v = speed(k, p)
                pts, drops = points(k, p)
                for nkey, px, py in pts:
                    succ.append((nkey, px, py, None, straight((x, y), (px, py)) / v))
                for tkey, tx_, ty_, land in drops:
                    drop_of[tkey] = land
                    succ.append((tkey, tx_, ty_, [(k, p)], straight((x, y), (tx_, ty_)) / v))
                if (k, p) in goals:
                    gx, gy = goals[k, p]
                    succ.append(("goal", b[0], b[1], [], straight((x, y), (gx, gy)) / v + straight((gx, gy), b) / run))
        for nkey, px, py, polys2, c in succ:
            if nkey == key or nkey in seen:
                continue
            nd = d + c
            if nd < dist.get(nkey, math.inf):
                dist[nkey] = nd
                if polys2 is None:
                    polys2 = owners.setdefault(nkey, owners_of(M, nkey))
                where[nkey] = (px, py, polys2)
                heapq.heappush(heap, (nd, nkey))
    return None


drop_of, owners = {}, {}


def owners_of(M, key):
    if key[0] == "e":
        return [(key[1], key[2]), (key[1], key[3])]
    sk, ax, i, j, q, r = key[1:7]
    nk = (sk[0] - 1, sk[1]) if ax == 0 else (sk[0], sk[1] - 1)
    return [(sk, i), (nk, q)]


def stand(M, p):
    """The polygons a place stands on, as Walk.lua's standing(): [(ADT key, polygon, x, y)]."""
    x, y = p[0], p[1]
    z = p[2] if len(p) > 2 else None
    tx, ty = int(32 - y // TILE) - 1, int(32 - x // TILE) - 1
    A = M.adts.get((tx, ty))
    if A is None or not A.m:
        return []
    px, pz = (y - A.y0) / mesh.CS, (x - A.x0) / mesh.CS
    held = A.holding(np.array([px]), np.array([pz]))[0]
    contacts = [(q, h) for q, h in held if z is None or abs((A.base + h) * mesh.CH - z) <= mesh.CLIMB * mesh.CH]
    if contacts:
        if len({h for _, h in contacts}) != 1:
            return []
        return [((tx, ty), q, x, y) for q, _ in contacts]
    near = A.nearest(px, pz, OFF / mesh.CS)
    if not near:
        return []
    q, sx, sz, _ = near[0]
    return [((tx, ty), q, A.x0 + sz * mesh.CS, A.y0 + sx * mesh.CS)]


# -- the cases -----------------------------------------------------------------------------------------------------

def cases():
    ground, wall, wall_x, slab, ramp, quad = tw.ground, tw.wall, tw.wall_x, tw.slab, tw.ramp, tw.quad
    # 1 open ground
    M = tw.one(ground(0.0))
    lua = lua_for(M)
    a, b = (100.0, 120.0), (400.0, 380.0)
    w = walk(lua, a, b)
    check("1 open ground: one straight leg at run speed (%.2f s)" % (w["seconds"] or -1),
          len(w["pts"]) == 2 and abs(w["seconds"] - straight(a, b) / RUN) < 1e-9)

    # 2 a wall with a door
    tris = ground(0.0) + slab(248, 252, -20, 300, 6, 0, under=False) + slab(248, 252, 303, TILE + 20, 6, 0, under=False)
    M = tw.one(tris)
    lua = lua_for(M)
    a, b = (200.0, 100.0), (300.0, 100.0)
    w = walk(lua, a, b)
    legs = list(zip(w["pts"], w["pts"][1:]))
    # a polygon's edge is within Recast's contour error (MAX_ERR cells) and a cell (what a solid touches) of the walls'
    e = (bake.MAX_ERR + 1) * mesh.CS
    inner = [((248 + e, -20), (248 + e, 300 - e)), ((252 - e, -20), (252 - e, 300 - e)), ((248 + e, 300 - e), (252 - e, 300 - e)),
             ((248 + e, 303 + e), (248 + e, TILE)), ((252 - e, 303 + e), (252 - e, TILE)), ((248 + e, 303 + e), (252 - e, 303 + e))]
    through = not any(crosses(p, q, u, v) for p, q in legs for u, v in inner)
    check("2 a wall with a door: through the door, no leg into the wall further than the mesh's error", w["seconds"] is not None and
          through and any(298 <= p[1] <= 305 and 246 <= p[0] <= 254 for p in w["pts"]))
    ref = reference(M, a, b)
    check("6 ... the search's seconds Dijkstra's (%.6f, %.6f)" % (w["searched"] or -1, ref or -1),
          ref is not None and abs(w["searched"] - ref) < 1e-6 and w["seconds"] <= w["searched"] + 1e-9)

    # 3 a ledge: high ground x < 108, a drop to the low ground, a ramp up along y > 400
    h = 8.0
    tris = ground(h, x1=108, y1=400) + ground(0.0, x0=108) + wall(108, -20, 400, 0, h) + \
        ramp(108, 140, 400, 440, h, 0) + ground(h, x1=108, y0=400)
    M = tw.one(tris)
    lua = lua_for(M)
    down = walk(lua, (60.0, 100.0, h), (200.0, 100.0, 0.0))
    up = walk(lua, (200.0, 100.0, 0.0), (60.0, 100.0, h))
    check("3 the longer ramp beats a survivable drop", down["seconds"] is not None and
          not any(p[2] for p in down["pts"]) and max(p[1] for p in down["pts"]) >= 400)
    check("3 ... up it only by the ramp", up["seconds"] is not None and not any(p[2] for p in up["pts"]) and
          max(p[1] for p in up["pts"]) >= 400)
    tris = ground(h, x1=108) + ground(0.0, x0=108) + wall(108, -20, TILE + 20, 0, h)
    M = tw.one(tris)
    lua = lua_for(M)
    down = walk(lua, (60.0, 100.0, h), (200.0, 100.0, 0.0))
    check("3 no ramp: a required drop", down["seconds"] and sum(p[2] for p in down["pts"]) == 1)
    w = walk(lua, (200.0, 100.0, 0.0), (60.0, 100.0, h))
    check("3 ... with no ramp, no way up (%s)" % w["reason"], w["seconds"] is None and w["expanded"] == 0)

    # 4 deep water, 5 two ADTs
    inside = lambda x, y: -20 <= x < 556 and -20 <= y < 556
    M = tw.one(ground(-6.0), [(-20, 556, -20, 556, 0.0, WATER)])
    lua = lua_for(M)
    a, b = (100.0, 100.0), (300.0, 250.0)
    w = walk(lua, a, b)
    check("4 deep water: a straight swim at swim speed", w["seconds"] is not None and len(w["pts"]) == 2 and
          abs(w["seconds"] - straight(a, b) / SWIM) < 1e-9)
    M = tw.joined({(31, 31): (ground(0.0, y1=TILE), ()), (30, 31): (ground(0.0, y0=0.0, oy=TILE), ())})
    lua = lua_for(M)
    a, b = (100.0, 400.0), (300.0, TILE + 150.0)
    w = walk(lua, a, b)
    check("5 two ADTs: over their seam, no slower than the search, certificate %.4f" % ((w["seconds"] or 0) / (straight(a, b) / RUN)),
          w["seconds"] is not None and straight(a, b) / RUN - 1e-9 <= w["seconds"] <= w["searched"] + 1e-9)
    ref = reference(M, a, b)
    check("6 ... the search's seconds Dijkstra's over a seam", ref is not None and abs(w["searched"] - ref) < 1e-6)

    # 7 slices
    tris = ground(0.0) + wall(250.0, -20, 300, 0, 6) + wall(250.0, 303, TILE + 20, 0, 6) + wall_x(150, 300, 400, 0, 6)
    M = tw.one(tris)
    lua = lua_for(M)
    whole = walk(lua, (200.0, 100.0), (330.0, 200.0))
    sliced = walk(lua, (200.0, 100.0), (330.0, 200.0), budget=1)
    check("7 slices: a walk stopped after every unit gives the way run whole (%d steps)" % sliced["steps"],
          whole["pts"] == sliced["pts"] and whole["seconds"] == sliced["seconds"] and sliced["steps"] > whole["expanded"])

    # 8 heights: a bridge over a river
    # (the ground's quads are 16 yd from -20: 236 and 300 are on their lines)
    tris = ground(-8.0, x0=236, x1=300) + ground(0.0, x1=236) + ground(0.0, x0=300) + slab(232, 304, 300, 310, 1.0, 0.6)
    M = tw.one(tris, [(236, 300, -20, 556, -1.0, WATER)])
    lua = lua_for(M)
    deck = walk(lua, (220.0, 305.0, 0.0), (270.0, 305.0, 1.0))
    water = walk(lua, (270.0, 200.0), (270.0, 305.0, -2.3))
    check("8 heights: on the deck at its height (%.1f s)" % (deck["seconds"] or -1),
          deck["seconds"] is not None and abs(deck["seconds"] - straight((220, 305), (270, 305)) / RUN) < 0.5)
    check("8 ... in the water under it at the water's (%.1f s)" % (water["seconds"] or -1),
          water["seconds"] is not None and abs(water["seconds"] - straight((270, 200), (270, 305)) / SWIM) < 0.5)

    # 9 off the mesh
    M = tw.one(ground(0.0, skip=lambda x, y: 204 <= x < 252 and 204 <= y < 252))
    lua = lua_for(M)
    far = walk(lua, (230.0, 230.0), (100.0, 100.0))
    near = walk(lua, (206.0, 230.0), (100.0, 100.0))
    check("9 a place further than 3 yd from any polygon has no way (%s)" % far["reason"], far["seconds"] is None)
    check("9 a nearby projection cannot start a walk", near["seconds"] is None and near["expanded"] == 0)

    # 10 a lake
    lake = lambda x, y: 172 <= x < 348 and 172 <= y < 348
    tris = ground(-6.0, skip=lambda x, y: not lake(x, y)) + ground(0.0, skip=lake)
    M = tw.one(tris, [(172, 348, 172, 348, 0.0, WATER)])
    lua = lua_for(M)
    a, b = (150.0, 260.0), (370.0, 260.0)
    fast = walk(lua, a, b, run=14.0)
    even = walk(lua, a, b, run=SWIM, swim=SWIM)
    check("10 a lake: at run 14 the way goes round it", fast["seconds"] is not None and not any(p[3] for p in fast["pts"]))
    check("10 ... at equal speeds straight across", even["seconds"] is not None and abs(even["seconds"] - straight(a, b) / SWIM) < 1e-6)
    shore = walk(lua, (150.0, 200.0), (260.0, 300.0), run=7.0, swim=SWIM)
    ref = reference(M, (150.0, 200.0), (260.0, 300.0))
    check("10 ... the shore crossing slid: no slower than the search (%.2f <= %.2f)" % (shore["seconds"] or -1, shore["searched"] or -1),
          shore["seconds"] is not None and shore["seconds"] <= shore["searched"] + 1e-9 and abs(shore["searched"] - ref) < 1e-6)

    # 11 a goal no walk reaches
    tris = ground(0.0) + wall(250.0, -20, TILE + 20, 0, 30)
    M = tw.one(tris)
    lua = lua_for(M)
    w = walk(lua, (100.0, 100.0), (400.0, 100.0))
    check("11 a goal no walk reaches: no way, before any point is expanded", w["seconds"] is None and w["expanded"] == 0)

    # 6 at random: walls, ponds, ledges
    rng = random.Random(7)
    worst = 0
    for trial in range(6):
        tris = ground(0.0)
        for _ in range(8):
            x = rng.uniform(60, 470)
            y0 = rng.uniform(-20, 400)
            tris += wall(x, y0, y0 + rng.uniform(20, 150), 0, 6) if rng.random() < 0.5 else wall_x(x, y0, y0 + rng.uniform(20, 150), 0, 6)
        for _ in range(2):
            x, y = rng.uniform(60, 400), rng.uniform(60, 400)
            tris += slab(x, x + 30, y, y + 30, 4.0, 3.0)
        M = tw.one(tris)
        lua = lua_for(M)
        for _ in range(3):
            a = (rng.uniform(20, 510), rng.uniform(20, 510))
            b = (rng.uniform(20, 510), rng.uniform(20, 510))
            run = rng.choice((7.0, 4.0))
            w = walk(lua, a, b, run=run)
            ref = reference(M, a, b, run=run)
            if (w["seconds"] is None) != (ref is None):
                worst = 1
            elif ref is not None:
                ok = abs(w["searched"] - ref) < 1e-6
                bound = straight(a, b) / max(run, SWIM) - 1e-9 <= w["seconds"] <= w["searched"] + 1e-9
                worst = max(worst, 0 if ok and bound else 1)
                if not (ok and bound):
                    print("   %s -> %s: searched %.6f reference %.6f seconds %.6f" % (a, b, w["searched"], ref, w["seconds"]))
    check("6 at random: the search's seconds Dijkstra's, the way no slower than the search and not under the bound", worst == 0)

    # 6b multi-target WalkFrom: sequential targets from one start match independent Walk exactly with fewer expansions
    tris = ground(0.0) + wall(220, -20, 420, 0, 6) + slab(100, 140, 100, 140, 4.0, 3.0) + slab(300, 340, 300, 340, 12.0, 11.0)
    M = tw.one(tris)
    lua = lua_for(M)
    a = (80.0, 80.0)
    targets = [(450.0, 100.0), (440.0, 120.0), (150.0, 150.0), (320.0, 320.0, 12.0), (120.0, 120.0, 0.0), (480.0, 480.0)]
    multi = lua.eval("""function(ax, ay, ts)
        local T = WC.Travel
        local src = T.WalkFrom({ c = 1, x = ax, y = ay }, { run = 7, swim = 4.72 })
        local out = {}
        for i = 1, #ts do
            local t = ts[i]
            local j = src.To({ c = 1, x = t[1], y = t[2], z = t[3] })
            while not j.Step(function() return true end) do end
            out[i] = { j.searched or -1, j.seconds or -1, j.expanded or 0, j.reason or "" }
        end
        src.Close()
        return out
    end""")
    ts_lua = lua.table_from([lua.table_from(list(t)) for t in targets])
    got = multi(a[0], a[1], ts_lua)
    ok_m, exp_ind, exp_m = True, 0, 0
    for i, t in enumerate(targets, 1):
        ind = walk(lua, a, t)
        g = got[i]
        ms = None if g[1] < 0 else g[1]
        exp_ind += ind["expanded"]
        exp_m += g[3]
        if (ms is None) != (ind["searched"] is None):
            ok_m = False
        elif ms is not None and abs(ms - ind["searched"]) > 1e-6:
            ok_m = False
    check("6b WalkFrom multi-target: exact searched seconds across reachable/closed/unreachable targets (exp %d vs %d)" % (exp_m, exp_ind),
          ok_m and exp_m < exp_ind)


COUNT = r"""
return function(ax, ay, bx, by)
	local count, worst, askings = 0, 0, 0
	local hook = function() count = count + 1 end
	-- a hook is a coroutine's own: the walk's work runs in one
	local create = coroutine.create
	coroutine.create = function(f) local co = create(f) debug.sethook(co, hook, "", 100) return co end
	local job = WC.Travel.Walk({ c = 1, x = ax, y = ay }, { c = 1, x = bx, y = by }, { run = 7, swim = 4.72 })
	coroutine.create = create
	debug.sethook(hook, "", 100)
	local more = function()
		askings = askings + 1
		if count > worst then worst = count end
		count = 0
		return true
	end
	while not job.Step(more) do end
	debug.sethook()
	if count > worst then worst = count end
	return worst * 100, askings, job.seconds
end
"""


def units():
    tris = tw.ground(0.0)
    for i in range(12):
        tris += tw.wall(40.0 + 40 * i, -20 if i % 2 else 40, 490 if i % 2 else TILE + 20, 0, 6)
    M = tw.one(tris)
    lua = lua_for(M)
    worst, askings, seconds = lua.execute(COUNT)(10.0, 10.0, 520.0, 500.0)
    check("12 no unit of work without an asking of more(): at most %d of the VM's instructions (%d, %d askings)" % (WORK, worst, askings),
          seconds is not None and worst <= WORK)


def arrow():
    tris = tw.ground(0.0) + tw.slab(248, 252, -20, 300, 6, 0, under=False) + tw.slab(248, 252, 303, TILE + 20, 6, 0, under=False)
    L = game(tw.one(tris))
    g = L.globals()
    L.execute("""
local T = WC.Travel
PLANS = 0
local plan = T.Plan
T.Plan = function(...) PLANS = PLANS + 1 return plan(...) end
local words
for _, m in pairs(Made) do if m.kind == "FontString" then words = words or m end end
function tick(x, y)
    Player.north, Player.west, Player.speed, Player.run = x, y, 11.2, 11.2
    ARROW_FRAME:OnUpdate(1 / 60)
    RunJobs(20)
    local _, tx, ty = WC.Arrow.At()
    return words:GetText(), tx, ty, PLANS
end
Maps[3000] = { name = "door", cont = 1, north0 = 300, west0 = 100 }
Player.north, Player.west = 200, 100
PROVIDED.aim(3000, 0, 0, "door")
""")
    x, y = 200.0, 100.0
    shown = frames = back = into = blank = 0
    last = None
    grew = 0
    e = (bake.MAX_ERR + 1) * mesh.CS
    inner = [((248 + e, -20), (248 + e, 300 - e)), ((252 - e, -20), (252 - e, 300 - e)), ((248 + e, 300 - e), (252 - e, 300 - e)),
             ((248 + e, 303 + e), (248 + e, TILE)), ((252 - e, 303 + e), (252 - e, TILE)), ((248 + e, 303 + e), (252 - e, 303 + e))]
    for i in range(4000):
        if math.hypot(300 - x, 100 - y) < 1e-9:
            break
        words, tx, ty, plans = g.tick(x, y)
        if tx is None:
            if shown:
                blank += 1
            continue
        shown += 1
        # (the way's yards: "N yd"; before it, the straight line's to the aim, said with "planning")
        yards = int(words.split()[0]) if words and words.endswith(" yd") and words.split()[0].isdigit() else None
        if last is not None and yards is not None and yards > last:
            grew += 1
            print("   the yards grew from %d to %d at %.3f, %.3f (the needle at %.3f, %.3f)" % (last, yards, x, y, tx, ty))
        last = yards if yards is not None else last
        # never backwards against the way to the door then the aim; never a line into the wall's inside
        nx, ny = (250.0, 301.5) if x < 248 else (300.0, 100.0)
        if (tx - x) * (nx - x) + (ty - y) * (ny - y) < 0:
            back += 1
        if any(crosses((x, y), (tx, ty), u, v) for u, v in inner):
            into += 1
        d = math.hypot(tx - x, ty - y)
        if d == 0:
            print("   the needle at the player's own place, at %.6f, %.6f" % (x, y))
            back += 1
            break
        step = min(d, 11.2 / 60)
        x, y = x + (tx - x) * step / d, y + (ty - y) * step / d
        frames += 1
    arrived = math.hypot(300 - x, 100 - y) < 1
    check("13 the arrow through a door at mount speed: arrived in %d frames, %d plans, %d blank, %d backwards, %d into the wall, "
          "the yards grew %d times" % (frames, plans, blank, back, into, grew),
          arrived and plans == 1 and blank == 0 and back == 0 and into == 0 and grew == 0)


def sight():
    """15: T.Sight and T.Steer's sight on scenes: a wall's door seen through and the wall not; a ledge's drop no
    sight (one way, not a portal); each pair of a walk's points in a stretch in sight of each other (along a wall's
    face too: the funnel's corners are its vertices); walked from the walk's start to anywhere before the wall (the
    corridor moved along, Detour's movePosition), the needle at a corner in sight, the yards no fewer than the straight
    line to the door's far side and on."""
    door = tw.ground(0.0) + tw.slab(248, 252, -20, 300, 6, 0, under=False) + tw.slab(248, 252, 303, TILE + 20, 6, 0, under=False)
    h = 8.0
    ledge = tw.ground(h, x1=108) + tw.ground(0.0, x0=108) + tw.wall(108, -20, TILE + 20, 0, h)
    got = {}
    for name, tris in (("door", door), ("ledge", ledge)):
        L = game(tw.one(tris), arrow=False)
        L.execute("""
local T = WC.Travel
HOLD = {}
local sight = T.Sight
function T.Sight(c, at, x, y, tx, ty, visited)
    if visited then RAY_YARDS = math.sqrt((tx - x)^2 + (ty - y)^2) end
    return sight(c, at, x, y, tx, ty, visited)
end
function PLACE(x, y, z) while not T.Load(1, x, y, HOLD) do end return (T.Locate(1, x, y, z)) end
function SIGHT(ax, ay, az, bx, by) return (T.Sight(1, PLACE(ax, ay, az), ax, ay, bx, by)) end
function WALK(ax, ay, bx, by)
    local job = T.Walk({ c = 1, x = ax, y = ay }, { c = 1, x = bx, y = by }, { run = 7, swim = 4.72 })
    while not job.Step() do end
    JOB = job
    local pts = {}
    for i, p in ipairs(job.path) do pts[i] = { p.x, p.y, p.drop and 1 or 0 } end
    return pts
end
-- walked from the walk's start to x, y in steps of half a yard, a corridor of its own
function STEER(x, y)
    JOB.corridor.index = nil
    local p = JOB.path[1]
    local n = math.max(1, math.ceil(math.sqrt((x - p.x) ^ 2 + (y - p.y) ^ 2) / 0.5))
    local at, cx, cy, yards
    for i = 1, n do
        local sx, sy = p.x + (x - p.x) * i / n, p.y + (y - p.y) * i / n
        while not T.Load(1, sx, sy, HOLD) do end
        at = T.Locate(1, sx, sy, nil, at)
        cx, cy, yards = T.Steer(JOB, at, sx, sy)
    end
    return cx, cy, yards
end""")
        got[name] = L.globals()
    g = got["door"]
    for distance in (100, 2):
        g.WALK(100, 100, 100 + distance, 100)
        g.RAY_YARDS = None
        g.STEER(100, 100)
        assert g.RAY_YARDS and math.isclose(g.RAY_YARDS, 30 * 0.3056), (distance, g.RAY_YARDS)
    check("15 sight: not through a wall", not g.SIGHT(200.0, 100.0, None, 300.0, 100.0))
    check("15 ... through its door", g.SIGHT(200.0, 301.5, None, 300.0, 301.5))
    check("15 ... over open ground", g.SIGHT(200.0, 100.0, None, 230.0, 200.0))
    pts = [tuple(p.values()) for p in g.WALK(200.0, 100.0, 300.0, 100.0).values()]
    pairs = [(p, q) for p, q in zip(pts, pts[1:]) if not q[2]]
    # (from a thousandth of the way along: a corner is a vertex, and which of the polygons round it a body stands on
    # is the way it came, which a place asked cold does not know)
    seen = [g.SIGHT(p[0] + (q[0] - p[0]) * 1e-3, p[1] + (q[1] - p[1]) * 1e-3, 0.0, q[0], q[1]) for p, q in pairs]
    check("15 ... each of the walk's legs from its start in sight (%d of %d)" % (sum(seen), len(seen)), all(seen))
    far = [p for p in pts if p[0] > 252]
    bad = []
    for x0 in (150.0, 200.0, 240.0):
        for y0 in (20.0, 100.0, 200.0, 280.0, 320.0):
            cx, cy, yards = g.STEER(x0, y0)
            ok = cx is not None and g.SIGHT(x0, y0, 0.0, cx, cy) and yards >= straight((x0, y0), far[0]) - 1e-6
            if not ok:
                bad.append((x0, y0, cx, cy))
    check("15 ... walked to anywhere before the wall, the needle at a corner in sight (%s)" % (bad or "all 15"), not bad)
    g = got["ledge"]
    check("15 ... no sight down a ledge (its drop is one way)", not g.SIGHT(60.0, 100.0, h, 200.0, 100.0))


def _walks_recs():
    if not os.path.exists(WALKS):
        print("skip 14: no %s" % WALKS)
        return None
    root = os.path.join(os.path.dirname(HERE), "addon")
    if not os.path.isdir(os.path.join(root, "WowCompanion_Walk1")):
        print("skip 14: no shipped Kalimdor mesh")
        return None
    with open(WALKS) as f:
        T = json.load(f)
    return [T["silithus"]] + T["walks"]


_WALK_RUN = {}


def _walk_runner(addon_root=None):
    key = str(addon_root) if addon_root is not None else ""
    if key not in _WALK_RUN:
        root = str(addon_root) if addon_root is not None else os.path.join(os.path.dirname(HERE), "addon")
        lua = luagame.runtime()
        lua.execute(luagame.ENCODING)
        work_budget.install_clock(lua)
        lua.execute("WC = {} WC.Travel = {} InCombatLockdown = function() return false end")
        lua.execute(open(os.path.join(root, "WowCompanion_Travel", "Walk.lua"), encoding="utf-8").read())
        g = lua.globals()

        def load(n):
            n = luagame._raw(n).decode()
            d = os.path.join(root, n)
            for f in sorted(os.listdir(d)):
                if f.endswith(".lua"):
                    lua.execute(open(os.path.join(d, f), "rb").read())
            return True

        g.PY_LOAD = load
        g.PY_HAS = lambda n: os.path.isdir(os.path.join(root, luagame._raw(n).decode()))
        lua.execute("""
local T = WC.Travel
T.Game.CanLoad = function(n) return PY_HAS(n) end
T.Game.LoadAddOn = function(n) return PY_LOAD(n) end
T.Game.Inflate = function(s) return C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(s), 1) end
""")
        _WALK_RUN[key] = lua.eval("""function(ax, ay, bx, by, bz, policy)
	local src = WC.Travel.WalkFrom({c=1,x=ax,y=ay}, {run=7,swim=4.72}, nil, policy)
	local job = src.To({c=1,x=bx,y=by,z=bz})
	local worst, total, worstWork, totalWork = 0, 0, 0, 0
	local stepBudget = 8 * %d
	while true do
		local t0 = CPU_MS()
		local w0 = WORK_INSTRUCTIONS()
		local stop = w0 + stepBudget
		local done = job.Step(function() return WORK_INSTRUCTIONS() < stop end)
		local dw = WORK_INSTRUCTIONS() - w0
		local dt = CPU_MS() - t0
		total = total + dt
		totalWork = totalWork + dw
		if dt > worst then worst = dt end
		if dw > worstWork then worstWork = dw end
		if done then break end
	end
	local sec, exp, drops, reason = job.seconds, job.expanded, job.drops, job.reason
	src.Close()
	return sec, exp, worst, total, drops, reason, worstWork, totalWork
end""" % work_budget.INSTR_PER_MS)
    return _WALK_RUN[key]


def _run_one_walk(item):
    i, r = item
    run = _walk_runner()
    ax, ay, bx, by, bz = r["pair"]
    # Walk 20 ended on polygon 1514 (tile 2782) in the baseline replay.
    # Keep that benchmark and separately reject its ambiguous raw pin.
    if i == 20:
        assert run(ax, ay, bx, by, bz)[5] == "floors"
        bz = -44.408738106269
    sec, exp, worst, total, drops, reason, worst_work, total_work = run(ax, ay, bx, by, bz)
    d = math.hypot(bx - ax, by - ay)
    is_slow = False
    drop_check = None
    if sec is not None and sec > r["seconds"] * 1.005:
        fastest = run(ax, ay, bx, by, bz, "fastest")
        if fastest[0] is None or fastest[0] > r["seconds"] * 1.005:
            is_slow = True
        else:
            drop_check = (f"14 walk {i}: slower only to avoid verified drops", drops == 0 and fastest[4] > 0)
    line = "   %2d %-11s d %5.0f today %6.1f mesh %7s ratio %5s cert %5s expanded %6d cpu %6.0f ms frame %4.1f ms work %d %s" % (
        i, r.get("zone", "Silithus FM"), d, r["seconds"], "%.1f" % sec if sec else "-", "%.3f" % (sec / r["seconds"]) if sec else "-",
        "%.3f" % (sec / (d / RUN)) if sec else "-", exp, total, worst, worst_work, reason or "")
    return (i, sec / r["seconds"] if sec else None, sec is None, is_slow, worst, total, worst_work, total_work, drop_check, line)


def _measure_walks_work(root):
    recs = _walks_recs()
    run = _walk_runner(addon_root=root / "addon")
    worst_step, total_work = 0, 0
    for i, r in enumerate(recs):
        ax, ay, bx, by, bz = r["pair"]
        if i == 20:
            bz = -44.408738106269
        _, _, _, _, _, _, w_step, w_tot = run(ax, ay, bx, by, bz)
        worst_step = max(worst_step, int(w_step))
        total_work += int(w_tot)
    return {"worst_step_work": worst_step, "total_work": total_work}


def _finish_walks(all_entries):
    all_entries.sort(key=lambda e: e[0])
    rows, slow, lost, worstFrame, cpu, worstStepWork, totalWork = [], [], [], 0, 0, 0, 0
    for i, ratio, is_lost, is_slow, worst, total, worst_work, total_work, drop_check, line in all_entries:
        worstFrame, cpu = max(worstFrame, worst), cpu + total
        worstStepWork, totalWork = max(worstStepWork, int(worst_work)), totalWork + int(total_work)
        if is_lost:
            lost.append(i)
        if is_slow:
            slow.append(i)
        if drop_check is not None:
            check(*drop_check)
        print(line, flush=True)
        rows.append(ratio)
    done = [x for x in rows if x]
    print("   median ratio %.3f over %d walks; cpu %.1f s; worst step %d instr" % (
        sorted(done)[len(done) // 2], len(done), cpu / 1000, worstStepWork))
    check("14 the 41 walks finish but the known disagreements (%s)" % lost, set(lost) <= KNOWN)
    check("14 ... none slower than today's maps but %s (%s)" % (sorted(SLOWER), slow), set(slow) <= set(SLOWER))
    print(f"14 worst walk frame {worstFrame:.3f} ms CPU ({worstStepWork} instr)")
    work_budget.compare_to_base(
        "walk_41",
        ["addon"],
        _measure_walks_work,
        head={"worst_step_work": worstStepWork, "total_work": totalWork},
        key_files=[tw.Path(__file__) if hasattr(tw, "Path") else work_budget.TOOLS / "test_walk.py"],
    )


def walks41(workers=1):
    recs = _walks_recs()
    if recs is None:
        return
    indexed = list(enumerate(recs))
    if workers <= 1:
        _finish_walks([_run_one_walk(item) for item in indexed])
        return
    ordered = sorted(indexed, key=lambda item: -item[1]["seconds"])
    with multiprocessing.Pool(workers) as pool:
        entries = list(pool.imap_unordered(_run_one_walk, ordered, chunksize=1))
    _finish_walks(entries)


def _fixed_contacts_one(c):
    root = os.path.join(tw.ROOT, "addon")
    lua = places.walker(root)
    with open(os.path.join(root, pack.addon(c), "Map.lua"), encoding="ascii") as f:
        lua.execute(f.readline())
    index = places.contacts(lua, c)
    assert all(pid[0] in "ntlp" and v[3] for pid, v in index.items())
    reach = pack.read_blob(lua.globals().WC.Travel.Maps[c].reach)
    assert {i for i, level in enumerate(reach) if level == mesh.WALK} == {v[3][0] for v in index.values()}
    if c == 0:
        assert index["n84"][3] == [348]
    lua.execute(pack._places_lua(c, index))
    lua.execute("""
        local T, c = WC.Travel, ...
        for id,row in pairs(T.Maps[c].places) do
            local p = {c=c,x=row[1],y=row[2],z=row[3] or nil,id=id,key=id,node=true}
            local approach = T.Approach({p,p}, {}, {})
            local done, found
            repeat done, found = approach() until done
            local w = T.Walk(p,p,{run=7,swim=4.72})
            while not w.Step() do end
            assert(w.Step() and (found ~= nil) == (w.seconds ~= nil), id)
            assert((row[4] ~= nil) == (w.seconds ~= nil), id)
        end
    """, c)
    return len(index)


def fixed_contacts():
    total = sum(_fixed_contacts_one(c) for c in (0, 1, 2991))
    check("fixed transit index agrees with self walks on all continents (%d places)" % total, total >= 111)


def _run_task(task):
    kind, arg = task
    problems.clear()
    if kind == "fixed":
        return kind, _fixed_contacts_one(arg)
    cases()
    units()
    arrow()
    sight()
    return kind, list(problems)


def main():
    workers = guard.workers(4)
    # Each Kalimdor walk worker loads ~1.5 GB of mesh data; cap at 2 workers to stay under the 8 GB job limit.
    walk_workers = min(workers, 2)
    if "--walks" in sys.argv:
        walks41(workers=walk_workers)
    elif workers <= 1:
        fixed_contacts()
        cases()
        units()
        arrow()
        sight()
        walks41()
    else:
        tasks = [("fixed", 0), ("fixed", 1), ("synthetic", None), ("fixed", 2991)]
        fixed_total = 0
        with multiprocessing.Pool(min(workers, len(tasks))) as pool:
            for kind, res in pool.imap_unordered(_run_task, tasks, chunksize=1):
                if kind == "fixed":
                    fixed_total += res
                else:
                    problems.extend(res)
        check("fixed transit index agrees with self walks on all continents (%d places)" % fixed_total, fixed_total >= 111)
        walks41(workers=walk_workers)
    print("%d problems" % len(problems))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
