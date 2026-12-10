"""The walk between two places, WowCompanion_Travel's T.Walk (Walk.lua), under Lua 5.1 on walking maps made here.

    python tools/guard.py tools/test_walk.py        (needs numpy, scipy and lupa: the developers' Python, not -I)

Each case builds tiles by hand (test_walkmaps' Flat), packs them as tools/nav/pack.py does and walks:
  1. open ground: the way is one straight leg, its seconds its length at run speed
  2. a wall with a door: the way goes through the door, within a cell a leg of the straight lines through it
  2b. the samples' own walls, through the packs' bytes: a wall along a cell's edge with a door one sample wide
     (in sight through the door's sample, not through the wall beside it in the same cell; the way's corners in
     the door's sample, no leg through the wall), a pillar round one sample inside a cell (no sight through
     it, the way round it), a wall through the middle of a cell (a place each side stands on its own side:
     no sight between them, the way round by the wall's door; where its end is inside a cell, the samples of
     the one surface round it that it parts), a deck over water beside a shelf (onto it and off it by the
     cell's own step between its two surfaces), a leg up a ramp onto a deck looked along from the ground
     that goes on under it
  3. a cliff: down it by its drop, never up it; a 20 yard one is no way at all
  4. deep water: a straight swim at swim speed
  5. two tiles: one straight leg over their edge
  6. many walls at random: the search's seconds are Dijkstra's over the same steps and drops (scipy: half a cell
     at each surface's speed a step, a drop's cells run), and each leg of the way is in sight (the search's own
     sight, held again; against the walls' own lines in 2b)
  7. slices: a walk stopped after every step gives the way a walk run whole does
  8. heights: a place with a height stands on the surface nearest it, one without on any of its sample
  9. a place on no surface has no way
  10. sight (T.Sight): through a door's line, not through its wall, none from a place on no surface; each leg
     of the ways through random walls in sight
  11. far from the map's middle (negative cells), and back over a tile's edge
  12. the furthest point of a leg in sight (T.Furthest) from places at random among walls: in sight itself
     (T.Sight to it), the samples' corner it names on the line to it; among walls
     anywhere (every sample one surface, so what stops a line stops every line over that edge) no point of
     the leg sampled past it is in sight; a look makes no table however long its leg, and one stopped every
     few samples (more() false) and asked again gives what one run whole does
  13. the arrow followed (addon/WowCompanion_Nav/Arrow.lua itself on test_arrow's stand-in of the game, over
     the real planner, T.Walk, T.Sight and T.Furthest): a player who walks at the point of the way in sight,
     through a door and among walls at random, gets background searches, arrives, and at every step the needle is
     turned along the line to that point, its yards never grow, and while that point stays where it was the
     needle's does; no point of the leg past it is in sight at any step (so the needle never waits at a
     corner of the way for the next to come in sight: the point slides); in slices of a few clock reads the
     needle's points are those of a run with no limit, and following the certified path starts no further trip searches;
     around a symmetric wall, ties break deterministically, walking along the symmetry line keeps the shown way,
     crossing to the strictly shorter side replaces it once whole, and stopping on one's own feet never wipes it;
     down a cliff by its drop
  14. a lake between two places on its shores: at run 14 and swim 4.72 the way runs round it (the swim across
     is fewer cells and slower) and takes no longer than the search's own way over the cells, at equal speeds it
     swims straight across; the search's seconds Dijkstra's both times. A wall between a waded shelf and deep
     water with two doors a sample wide, three samples apart, in one cell: between a place on the shelf by one
     door and a place in the water by the other, the way is through the door that leaves the samples along
     the wall to the shelf (the way through the samples is the fastest, not the fewest: they are as many
     either way), whichever door that is
  15. the planner's bound, on maps of ponds, walls and a terrace at random, at speeds where either is the
     faster: no way takes less than its places' straight line at the faster speed (Plan.lua walks a walk only
     while that bound could still win); the search's seconds Dijkstra's there too; the ways swim and drop
  16. no call's work without an asking of more(): a walk, T.Sight and T.Furthest over two tiles of walls not
     yet loaded, plus T.Furthest on a long leg behind a long wall (many short turn-back rays), the Lua VM's
     instructions counted, do no more than WORK of them between two askings (or a call's start or end and the
     nearest), and one load or inflate at most (the map's three strings and each tile's are calls of their own)
  17. a goal whose sample holds the ground and a floor no walk reaches: the walk asks more() as often as one
     to the ground's own height, and as often where the ground has drops to lower ground as where it has none
     (the walk over the map's drops stops at the first component wanted, here before its first)
  18. a walk over two tiles while looks elsewhere read more tiles than the reader keeps, and the collector
     runs: the walk's tiles are its own until it is done, each one's bytes inflated once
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

import luagame  # noqa: E402

RUN, SWIM = 7.0, 4.72
# Upper bound on VM instructions between yields. Direct tile directory access must not grow with tile size.
WORK = 100000
FAILS = []


def check(what, ok):
    if not ok:
        FAILS.append(what)


def at(tx, ty):
    """A tile's least x and y in the world."""
    return (31 - ty) * TILE, (31 - tx) * TILE


PACKED = {}  # what packed() made, by its maps' content


def packed(flats, bare=()):
    """{(tx, ty): Flat} built, joined and packed: (the joined tiles, the data addons' files). A map whose tiles
    are what an earlier one's were is that one's, not built again (the arrow's tests walk one map many ways)."""
    import hashlib
    h = hashlib.sha1(repr(sorted(bare)).encode())
    for key in sorted(flats):
        f = flats[key]
        h.update(repr(key).encode())
        for a in (f.heights, f.base, f.holes, f.has, f.liquids, f.triangles) + tuple(f.pools):
            h.update(repr(a.shape).encode())
            h.update(np.ascontiguousarray(a).tobytes())
    content = h.digest()
    if content not in PACKED:
        PACKED[content] = _packed(flats, bare)
    return PACKED[content]


def _packed(flats, bare):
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
    for key in bare:
        held = np.array([0xFFFF], np.uint16)
        lv[key] = {"cell": np.array([0], np.uint16), "z": np.array([0.0], np.float32), "kind": np.array([1], np.uint8),
                   "comp": np.array([0], np.int32), "held": held, "along_u": pack._both(held, 0), "along_v": pack._both(held, 1),
                   "walks": np.zeros((0, 4), np.int64), "falls": np.zeros((0, 5), np.int64)}
    tiles, head = pack.pack(lv, whole)
    return lv, pack.sources(1, tiles, head)


def maps(flats, lua=None, bare=()):
    """{(tx, ty): Flat} packed (packed()) and loaded: (the Lua state with Travel's reader and the maps loaded on
    demand, the joined tiles). lua: a state that holds WC.Travel already (the reader joins it). bare: tiles
    packed beside them that hold one surface each, the whole of their first cell (tiles to read, not to walk)."""
    lv, addons = packed(flats, bare)
    if lua is None:
        lua = luagame.runtime(encoding="latin-1")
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
        function walk(from, to, every, run, swim)
            local job = WC.Travel.Walk(from, to, { run = run or %r, swim = swim or %r })
            local n = 0
            while not job.Step(function() n = n + 1 return not every or n %% every ~= 0 end) do end
            job.asked = n
            return job
        end
        -- the loads and inflates counted, and a walk under a count of the VM's instructions: the job, the most
        -- instructions between two askings of more() (or a call's start or end and the nearest), the most loads
        -- and inflates in one such stretch
        LOADS = 0
        local G = WC.Travel.Game
        local load, inflate = G.LoadAddOn, G.Inflate
        G.LoadAddOn = function(...) LOADS = LOADS + 1 return load(...) end
        G.Inflate = function(...) LOADS = LOADS + 1 return inflate(...) end
        function worked(from, to)
            local job = WC.Travel.Walk(from, to, { run = %r, swim = %r })
            local count, last, lastLoads, most, mostLoads = 0, 0, 0, 0, 0
            local function mark()
                most, mostLoads = math.max(most, count - last), math.max(mostLoads, LOADS - lastLoads)
                last, lastLoads = count, LOADS
            end
            local function more() mark() return true end
            debug.sethook(function() count = count + 100 end, "", 100)
            local done
            repeat
                last, lastLoads = count, LOADS
                done = job.Step(more)
                mark()
            until done
            debug.sethook()
            return job, most, mostLoads
        end
        function workedSight(a, b)
            local count, last, lastLoads, most, mostLoads = 0, 0, 0, 0, 0
            local function mark()
                most, mostLoads = math.max(most, count - last), math.max(mostLoads, LOADS - lastLoads)
                last, lastLoads = count, LOADS
            end
            local function more() mark() return true end
            debug.sethook(function() count = count + 100 end, "", 100)
            local s
            repeat
                last, lastLoads = count, LOADS
                s = WC.Travel.Sight(a, b, more)
                mark()
            until s ~= nil
            debug.sethook()
            return s, most, mostLoads
        end
        function workedFurthest(a, p, q)
            local count, last, lastLoads, most, mostLoads = 0, 0, 0, 0, 0
            local function mark()
                most, mostLoads = math.max(most, count - last), math.max(mostLoads, LOADS - lastLoads)
                last, lastLoads = count, LOADS
            end
            local function more() mark() return true end
            debug.sethook(function() count = count + 100 end, "", 100)
            local r
            repeat
                last, lastLoads = count, LOADS
                r = WC.Travel.Furthest(a, p, q, more)
                mark()
            until r ~= nil
            debug.sethook()
            return r, most, mostLoads
        end""" % (RUN, SWIM, RUN, SWIM))
    return lua, lv


def wet(flat, bed):
    """Water at height 0 over the quads of flat (a tile at the world's origin, its ground bed(x, y)) whose ground
    dips under it at a corner: none under dry land."""
    flat.water(0.0)
    keep = [min(bed(TILE - (r + i) * UNIT, TILE - (c + j) * UNIT) for i in (0, 1) for j in (0, 1)) < 0
            for r, c in flat.liquids[:, :2].astype(int).tolist()]
    flat.liquids = flat.liquids[np.array(keep)]
    return flat


def sees(lua, a, b, why=False, on=None, every=None):
    """T.Sight from world point a (with its height, when it has a third number) to b (on surface on of its cell,
    when given), run whole (every: more() false at every such asking): True or False (with its reason, why)."""
    ok, reason = compiled(lua, "TestSees", """function(a, b, on, every)
        local s, why
        local n = 0
        local from, to = { c = 1, x = a[1], y = a[2], z = a[3] }, { c = 1, x = b[1], y = b[2], o = on }
        repeat s, why = WC.Travel.Sight(from, to, function() n = n + 1 return not every or n % every ~= 0 end) until s ~= nil
        return s, why
    end""")(lua.table_from(a), lua.table_from(b), on, every)
    return (ok, reason) if why else ok


def compiled(lua, name, source):
    """source's function, compiled once a Lua state (kept there as the global name)"""
    g = lua.globals()
    if g[name] is None:
        g[name] = lua.eval(source)
    return g[name]


def furthest(lua, a, p, q, every=None):
    """T.Furthest from world point a along the leg from p to q (a path's points), run whole (every: more() false
    at every such asking): (t, x, y, made, water). What it made is counted over a second
    look, the collector stopped from before the first: by then the reader's buffers are as long as the leg and
    Lua's own stack as deep as the look, and neither can have been shrunk since."""
    return compiled(lua, "TestFurthest", """function(a, p, q, every)
        local t, x, y, water
        local n = 0
        local from, more = { c = 1, x = a[1], y = a[2] }, function() n = n + 1 return not every or n % every ~= 0 end
        collectgarbage("stop")
        -- Identical call site, live locals and result arity on warm and measured
        -- passes. An extra local on the measured call alone can grow the Lua VM
        -- stack even for a callee doing nothing but arithmetic.
        local before,made
        for pass=1,2 do
            before=collectgarbage("count")
            repeat t,x,y,water=WC.Travel.Furthest(from,p,q,more) until t~=nil
            made=collectgarbage("count")-before
        end
        collectgarbage("restart")
        return t, x, y, made, water
    end""")(lua.table_from(a), p, q, every)


def furthest_held(lua, rnd, job, a, what, exact):
    """From places near a, the furthest point in sight of each leg of the walk job's path, held (exact: none
    past it in sight)."""
    ss = TILE / 512
    pts = list(job.path.values())
    for k in range(len(pts) - 1):
        if pts[k + 1].drop:
            continue
        for _ in range(3):
            e = (a[0] + rnd.uniform(-12, 12), a[1] + rnd.uniform(-12, 12))
            t, vx, vy, made, water = furthest(lua, e, pts[k], pts[k + 1])
            check("%s: a look makes no table (%s KB over a leg of %.0f yd)" % (what, made, math.dist((pts[k].x, pts[k].y), (pts[k + 1].x, pts[k + 1].y))), made == 0)
            sl = furthest(lua, e, pts[k], pts[k + 1], every=3)
            check("%s: a look stopped every few samples is the look run whole" % what, (sl[0], sl[1], sl[2], sl[4]) == (t, vx, vy, water))
            point = lambda u: (pts[k].x + (pts[k + 1].x - pts[k].x) * u, pts[k].y + (pts[k + 1].y - pts[k].y) * u)
            if t is False:
                if exact:
                    check("%s: no point of a leg in sight, yet one is" % what, not any(sees(lua, e, point(i / 40)) for i in range(41)))
                continue
            h = point(t)
            # held back by a corner, the point is the last in sight: the line to it is the one through the
            # corner, and the points of the leg just short of it are in sight by the lines just clear of the
            # corner (a point that is on an edge between two samples is in no one sample for T.Sight to end in:
            # the arrow followed holds those)
            near = point(t - 0.02 / max(math.dist(point(0), point(1)), 0.02)) if vx is not None else h
            edge = min(abs(near[0] / ss - round(near[0] / ss)), abs(near[1] / ss - round(near[1] / ss))) < 1e-6
            if not edge and (vx is None or t > 0.02 / max(math.dist(point(0), point(1)), 0.02)):
                check("%s: the furthest point of a leg in sight is in sight (%s, %s by %s, from %s)" % (what, near, t, (vx, vy), e), sees(lua, e, near))
            if vx is not None:
                cross = (vx - e[0]) * (h[1] - e[1]) - (vy - e[1]) * (h[0] - e[0])
                check("%s: the corner the sight turns about on the line to the point, a samples' corner" % what,
                      abs(cross) < 1e-6 * max(1.0, math.dist(e, h)) and abs(vx / ss - round(vx / ss)) < 1e-9 and abs(vy / ss - round(vy / ss)) < 1e-9)
            if exact:
                past = [u for u in (t + (1 - t) * i / 40 for i in range(1, 41)) if u > t and sees(lua, e, point(u))]
                check("%s: a point of the leg past the furthest in sight (%s past %s, from %s)" % (what, past[:1], t, e), not past)


def follow(flats, a, b, what, step=0.5, exact=False, slice=None, bg_slice=None):
    """The arrow itself aimed at b for a player at a, who then walks at the point of the way in sight (slice: the
    background's turns end after so many clock reads; bg_slice: run only one search slice of bg_slice clock reads
    per walking position so slow searches span many positions): the needle's points and the points in sight."""
    import harness_arrow
    lua = luagame.runtime(encoding="latin-1")
    harness_arrow.game(lua)
    travel = os.path.join(HERE, "..", "addon", "WowCompanion_Travel")
    for f in ("TravelData.lua", "Travel.lua", "Plan.lua"):
        lua.execute(open(os.path.join(travel, f), encoding="utf-8").read())
    maps(flats, lua)
    lua.execute("""
        local plan = WC.Travel.Plan
        PLANS, OVERLAP = 0, false
        local active = 0
        function WC.Travel.Plan(...)
            PLANS = PLANS + 1
            active = active + 1
            if active > 1 then OVERLAP = true end
            local job = plan(...)
            local step = job.Step
            function job.Step(more)
                SEARCH = true
                local done = step(more)
                if done then active = active - 1 end
                return done
            end
            return job
        end
        -- One search slice per sampled position. Finish the look so its geometry can be checked
        -- at that exact position; a slow search spans many positions, as it does in play.
        function walking(slice)
            for i = 1, #Jobs do
                local job = table.remove(Jobs, 1)
                SEARCH = false
                local done = job(Clock + slice)
                if SEARCH then
                    if not done then Jobs[#Jobs + 1] = job end
                else
                    while not done do done = job(Clock + 1e9) end
                end
            end
        end
    """)
    lua.execute(open(os.path.join(HERE, "..", "addon", "WowCompanion_Nav", "Arrow.lua"), encoding="utf-8").read())
    G = lua.globals()
    G.Maps[3000] = lua.table_from({"cont": 1, "north0": b[0], "west0": b[1], "name": "There"})
    P, frame, words = G.Player, G.ARROW_FRAME, [w for w in G.Made.values() if w.kind == "FontString"][0]
    P.north, P.west, P.cont, P.speed = a[0], a[1], 1, 0

    def frames(n=1):
        for _ in range(n):
            frame.OnUpdate(frame, 0.016)
            G.RunJobs(slice)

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
        return []
    pos = a
    seen = [(at, hit)]
    P.speed = 7
    for _ in range(int(yards / step) + 10):
        d = math.dist(pos, hit)
        if hit == b and d < 1e-9:
            break
        move = min(step, d)
        new = (pos[0] + (hit[0] - pos[0]) / d * move, pos[1] + (hit[1] - pos[1]) / d * move)
        P.north, P.west = new
        if bg_slice is not None:
            frame.OnUpdate(frame, step / RUN)
            G.walking(bg_slice)
            frame.OnUpdate(frame, 0)  # present the steering turn
            G.walking(bg_slice)  # service its separately queued map
        else:
            frames(2)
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
        seen.append((at, hit))
    check("%s: arrives (%.1f yd short)" % (what, math.dist(pos, b)), math.dist(pos, b) < 1e-6)
    check("%s: no trip searches on the walked path (%d, overlap=%s)" % (what, G.PLANS, G.OVERLAP), G.PLANS == 1 and not G.OVERLAP)
    return seen


def walk(lua, a, b, every=None, speeds=(None, None)):
    place = lambda p: lua.table(c=1, x=p[0], y=p[1], z=p[2] if len(p) > 2 else None)
    return lua.eval("walk")(place(a), place(b), every, *speeds)


def path_of(job):
    return [(p.x, p.y) for p in job.path.values()] if job.path else None


def length(points):
    return sum(math.dist(points[i], points[i + 1]) for i in range(len(points) - 1))


def dijkstra_seconds(lv, a, b, run=RUN, swim=SWIM):
    """The least seconds from the surfaces that hold world point a's sample to those of b's over the tiles' steps
    and drops (scipy), as T.Walk's search counts them: a step into the next cell is half a cell at each of the
    two surfaces' speeds (run on ground, swim on water), a step between two surfaces of one cell nothing, a drop
    the cells between its two cells at run speed."""
    from scipy.sparse import coo_matrix
    from scipy.sparse.csgraph import dijkstra
    cs = TILE / 128
    keys = sorted(lv)
    base, total = {}, 0
    for k in keys:
        base[k] = total
        total += len(lv[k]["cell"])
    src, dst, w = [], [], []
    for k in keys:
        # its steps and drops, each once: (kind, the surface left, the tile and surface ended on), one number each
        n = tw.read_nodes(lv, k).astype(np.int64)
        kind, a_, tx, ty, b_ = n[:, 0], n[:, 1], n[:, 3], n[:, 4], n[:, 5]
        assert (a_ < 1 << 21).all() and (b_ < 1 << 21).all() and ((tx >= 0) & (tx < 64) & (ty >= 0) & (ty < 64)).all()
        one = np.unique((((kind << 21 | a_) << 6 | tx) << 6 | ty) << 21 | b_)
        kind, a_, tx, ty, b_ = one >> 54, one >> 33 & (1 << 21) - 1, one >> 27 & 63, one >> 21 & 63, one & (1 << 21) - 1
        # each end's cell on the map's grid, and the half cell's seconds at its surface's speed
        ca = lv[k]["cell"][a_].astype(np.int64)
        ga = ((31 - k[1]) * 128 + ca // 128, (31 - k[0]) * 128 + ca % 128)
        cb, half_b, at_b = np.zeros(len(one), np.int64), np.zeros(len(one)), np.zeros(len(one), np.int64)
        for t2 in set(zip(tx.tolist(), ty.tolist())):
            sel = (tx == t2[0]) & (ty == t2[1])
            cb[sel] = lv[t2]["cell"][b_[sel]]
            half_b[sel] = cs / 2 / np.where(lv[t2]["kind"][b_[sel]] == 1, run, swim)
            at_b[sel] = base[t2]
        gb = ((31 - ty) * 128 + cb // 128, (31 - tx) * 128 + cb % 128)
        cells = np.abs(ga[0] - gb[0]) + np.abs(ga[1] - gb[1])
        half_a = cs / 2 / np.where(lv[k]["kind"][a_] == 1, run, swim)
        cost = np.where(kind == 1, cells * cs / run, np.where(cells != 0, half_a + half_b, 0.0))
        cost[cost == 0] = 1e-12
        walk = kind == 0
        src += [base[k] + a_, (at_b + b_)[walk]]
        dst += [at_b + b_, (base[k] + a_)[walk]]
        w += [cost, cost[walk]]
    src, dst, w = np.concatenate(src), np.concatenate(dst), np.concatenate(w)
    graph = coo_matrix((w, (src, dst)), shape=(total, total)).tocsr()

    def rows(p):
        ss = TILE / 512
        ix, iy = math.floor(p[0] / ss), math.floor(p[1] / ss)  # as Walk.lua: floor(x / SS)
        gx, gy = ix // 4, iy // 4
        tk = (31 - gy // 128, 31 - gx // 128)
        cell = (gx % 128) * 128 + gy % 128
        lo, hi = np.searchsorted(lv[tk]["cell"], [cell, cell + 1])
        return [base[tk] + r for r in range(lo, hi) if (int(lv[tk]["held"][r]) >> ((ix % 4) * 4 + iy % 4)) & 1]
    ra, rb = rows(a), rows(b)
    if not ra or not rb:
        return None
    dist = dijkstra(graph, directed=True, indices=ra, min_only=True)
    best = min(dist[r] for r in rb)
    return None if math.isinf(best) else float(best)


def same(got, want):
    """The search's seconds and Dijkstra's: both none, or the same."""
    return (got is None) == (want is None) and (got is None or abs(got - want) < 1e-6)


def crosses(p, q, a, b):
    """Whether the segments p q and a b cross (each strictly inside the other)."""
    side = lambda u, v, w: (v[0] - u[0]) * (w[1] - u[1]) - (v[1] - u[1]) * (w[0] - u[0])
    return side(p, q, a) * side(p, q, b) < 0 and side(a, b, p) * side(a, b, q) < 0


def main():
    # Calibrate the actual hot-look meter: recursion with no allocations is
    # zero across stack depths, a table on every call is always detected.
    control=luagame.runtime()
    control.execute("""WC={Travel={}}
        local function descend(n)
            if n==0 then return 1,2,3,4 end
            local a,b,c,d=descend(n-1)
            return a,b,c,d
        end
        WC.Travel.Furthest=function(a,n) return descend(n) end""")
    for depth in range(25):
        assert furthest(control,(0,0),depth,None)[3]==0
    control.execute("WC.Travel.Furthest=function() local t={1};return t[1],2,3,4 end")
    assert furthest(control,(0,0),1,None)[3]>0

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
    check("a door: the search's seconds are Dijkstra's", same(job.searched, dijkstra_seconds(lv, a, b)))
    check("sight: through the door's line, not through its wall",
          sees(lua, (200.0, 251.5), (400.0, 251.5)) is True and sees(lua, (200.0, 100.0), (400.0, 100.0)) is False)
    follow({(31, 31): door}, a, b, "the arrow through a door")

    # 2b: the samples' own walls. A wall along the cells' edge x = 300 (72 cells), its door the one sample of y
    # from 251.04 to 252.08 (sample 241), the second of its cell's four
    ss = TILE / 512
    gap = (241 * ss, 242 * ss)
    door = tw.Flat().quad((300.0, -5, 0), (300.0, gap[0], 0), (300.0, gap[0], 5), (300.0, -5, 5)).quad((300.0, gap[1], 0), (300.0, TILE + 5, 0), (300.0, TILE + 5, 5), (300.0, gap[1], 5))
    lua, lv = maps({(31, 31): door})
    row = 241.5 * ss
    check("a door one sample wide: in sight through its sample", sees(lua, (290.0, row), (310.0, row)) is True)
    check("a door one sample wide: not through the wall beside it, in the door's own cell", sees(lua, (290.0, row + ss), (310.0, row + ss)) is False
          and sees(lua, (290.0, row - ss), (310.0, row - ss)) is False and sees(lua, (290.0, row + 3 * ss), (310.0, row - ss)) is False
          and sees(lua, (290.0, row + 2 * ss), (310.0, row - 2 * ss)) is True)
    a, b = (290.0, 240.0), (310.0, 262.0)
    job = walk(lua, a, b)
    p = path_of(job)
    over = [p[i][1] + (p[i + 1][1] - p[i][1]) * (300.0 - p[i][0]) / (p[i + 1][0] - p[i][0]) for i in range(len(p) - 1) if p[i][0] < 300.0 < p[i + 1][0]] if p else []
    check("a door one sample wide: the way crosses the wall's line once, in the door's sample, its corners samples' middles (%s)" % p,
          len(over) == 1 and gap[0] <= over[0] <= gap[1] and len(p) > 2
          and all(abs(v / ss % 1 - 0.5) < 1e-9 for x, y in p[1:-1] for v in (x, y)))
    check("a door one sample wide: no leg through the wall, and the way little longer than the straight lines through the door",
          p is not None and not any(crosses(p[i], p[i + 1], (300.0, y0), (300.0, y1)) for i in range(len(p) - 1) for y0, y1 in ((-5, gap[0]), (gap[1], TILE + 5)))
          and abs(length(p) - job.seconds * RUN) < 1e-6 and length(p) <= math.dist(a, (300.0, row)) + math.dist((300.0, row), b) + 2 * ss)
    seen = follow({(31, 31): door}, a, b, "the arrow through a door one sample wide", exact=True)
    check("the arrow through a door one sample wide: in slices of three clock reads, the needle's points of a run with no limit",
          seen and follow({(31, 31): door}, a, b, "the arrow through a door one sample wide, in slices", exact=True, slice=3) == seen)
    follow({(31, 31): door}, a, b, "the arrow through a door one sample wide, slow background search", exact=True, bg_slice=3)

    # 13b: real Arrow.lua over real Walk.lua and Plan.lua: symmetric wall (deterministic tie-breaking, equal
    # alternate keeps the shown way, strictly faster shortcut replaces it once whole, stopping on own feet keeps it)
    sym_mid = 256 * ss
    sym = tw.Flat(lambda x, y: 0.0).quad((256 * ss, 240 * ss, -1), (256 * ss, 272 * ss, -1), (256 * ss, 272 * ss, 6), (256 * ss, 240 * ss, 6))
    sym_a, sym_b = (220 * ss, sym_mid), (292 * ss, sym_mid)
    lua_sym, _ = maps({(31, 31): sym})
    p_sym1 = path_of(walk(lua_sym, sym_a, sym_b))
    p_sym2 = path_of(walk(lua_sym, sym_a, sym_b, every=2))
    check("symmetric wall: T.Walk breaks ties deterministically", p_sym1 is not None and p_sym1 == p_sym2)
    import harness_arrow
    lua_arr = luagame.runtime(encoding="latin-1")
    harness_arrow.game(lua_arr)
    travel = os.path.join(HERE, "..", "addon", "WowCompanion_Travel")
    for f in ("TravelData.lua", "Travel.lua", "Plan.lua"):
        lua_arr.execute(open(os.path.join(travel, f), encoding="utf-8").read())
    maps({(31, 31): sym}, lua_arr)
    lua_arr.execute("local plan = WC.Travel.Plan PLANS = 0 function WC.Travel.Plan(...) PLANS = PLANS + 1 return plan(...) end")
    lua_arr.execute(open(os.path.join(HERE, "..", "addon", "WowCompanion_Nav", "Arrow.lua"), encoding="utf-8").read())
    GA = lua_arr.globals()
    GA.Maps[3000] = lua_arr.table_from({"cont": 1, "north0": sym_b[0], "west0": sym_b[1], "name": "Behind"})
    PA, frameA = GA.Player, GA.ARROW_FRAME
    PA.cont, PA.north, PA.west, PA.speed = 1, sym_a[0], sym_a[1], 0

    def settleA():
        for _ in range(4):
            frameA.OnUpdate(frameA, 0.016)
            GA.RunJobs()

    GA.PROVIDED.aim(3000, 0, 0, "behind")
    settleA()
    _, ax0, ay0 = tuple(lua_arr.eval("{ WC.Arrow.At() }").values())
    side0 = 1 if ay0 > sym_mid else -1
    # Step along the symmetry axis: both sides remain equal -> shown way stays on side0
    PA.speed = 7
    p0 = GA.PLANS
    PA.north = sym_a[0] + 4 * ss
    settleA()
    _, ax1, ay1 = tuple(lua_arr.eval("{ WC.Arrow.At() }").values())
    check("symmetric wall: equal alternate keeps shown side (plans %d)" % (GA.PLANS - p0),
          GA.PLANS > p0 and (1 if ay1 > sym_mid else -1) == side0)
    # Stop on one's own feet on real Walk.lua: way is not wiped
    r_before = len(GA.ROUTES)
    PA.north, PA.speed = sym_a[0] + 4.1 * ss, 0
    frameA.OnUpdate(frameA, 0.016)
    check("symmetric wall: stopping on own feet keeps shown way",
          GA.ROUTES[len(GA.ROUTES)].lines is not False and len(GA.ROUTES) == r_before)
    # Step onto the other side: going around the opposite end is now strictly faster -> replaces once whole
    r_before = len(GA.ROUTES)
    PA.speed = 7
    PA.west = sym_mid - side0 * 14 * ss
    settleA()
    _, ax2, ay2 = tuple(lua_arr.eval("{ WC.Arrow.At() }").values())
    check("symmetric wall: strictly faster side replaces shown way once",
          (1 if ay2 > sym_mid else -1) == -side0 and len(GA.ROUTES) == r_before + 1)
    GA.PROVIDED.release()
    # a pillar: walls round the one sample (161, 161), the second each way of its cell (40, 40)
    lo, hi = 161 * ss, 162 * ss
    pillar = tw.Flat()
    for (x0_, y0_), (x1_, y1_) in (((lo, lo), (hi, lo)), ((hi, lo), (hi, hi)), ((hi, hi), (lo, hi)), ((lo, hi), (lo, lo))):
        pillar.quad((x0_, y0_, -1), (x1_, y1_, -1), (x1_, y1_, 5), (x0_, y0_, 5))
    lua, lv = maps({(31, 31): pillar})
    mid = 161.5 * ss
    check("a pillar inside a cell: no sight through it, sight past it", sees(lua, (mid - 8, mid), (mid + 8, mid)) is False
          and sees(lua, (mid, mid - 8), (mid, mid + 8)) is False and sees(lua, (mid - 8, mid + ss), (mid + 8, mid + ss)) is True
          and sees(lua, (mid - 8, mid - 3), (mid + 8, mid + 3)) is False)
    job = walk(lua, (mid - 8, mid), (mid + 8, mid))
    p = path_of(job)
    box = (((lo, lo), (hi, lo)), ((hi, lo), (hi, hi)), ((hi, hi), (lo, hi)), ((lo, hi), (lo, lo)))
    check("a pillar inside a cell: the way goes round it",
          p is not None and len(p) > 2 and not any(crosses(p[i], p[i + 1], u, v) for i in range(len(p) - 1) for u, v in box) and length(p) > 16.0)
    check("a pillar inside a cell: no way into it", walk(lua, (mid - 8, mid), (mid, mid)).seconds is None)
    # a wall through the middle of the cells of x from 300 to 304.17, between their second and third samples, its
    # door far along it: two places of one cell, one each side
    wall = tw.Flat().quad((302.1, -5, 0), (302.1, 250, 0), (302.1, 250, 5), (302.1, -5, 5)).quad((302.1, 253, 0), (302.1, TILE + 5, 0), (302.1, TILE + 5, 5), (302.1, 253, 5))
    lua, lv = maps({(31, 31): wall})
    west, east = (301.5, 100.0), (303.0, 100.0)
    # (the door's cell is one surface round the wall's end: its samples of the door's three rows step across, its
    # fourth row's two do not though the surface holds both; the same along the other axis, the wall turned)
    check("a wall's end inside a cell: sight between the surface's own samples the wall does not part, none between those it parts",
          sees(lua, (301.5, 242.5 * ss), (303.0, 242.5 * ss)) is True and sees(lua, (301.5, 243.5 * ss), (303.0, 243.5 * ss)) is False)
    turned = tw.Flat().quad((-5, 302.1, 0), (250, 302.1, 0), (250, 302.1, 5), (-5, 302.1, 5)).quad((253, 302.1, 0), (TILE + 5, 302.1, 0), (TILE + 5, 302.1, 5), (253, 302.1, 5))
    lua2, _ = maps({(31, 31): turned})
    check("a wall's end inside a cell, along the other axis: the same",
          sees(lua2, (242.5 * ss, 301.5), (242.5 * ss, 303.0)) is True and sees(lua2, (243.5 * ss, 301.5), (243.5 * ss, 303.0)) is False)
    for z in ((), (0.0,)):
        what = "a wall through a cell, places %s a height" % ("with" if z else "without")
        check("%s: no sight from one side to the other" % what, sees(lua, west + z, east) is False and sees(lua, east + z, west) is False)
        job = walk(lua, west + z, east + z)
        p = path_of(job)
        check("%s: the way goes round by the door (%s)" % (what, job.seconds and job.seconds * RUN),
              p is not None and job.seconds * RUN > 2 * 150 and any(250 < y < 253 for x, y in p)
              and not any(crosses(p[i], p[i + 1], (302.1, -5), (302.1, 250)) for i in range(len(p) - 1)))
        check("%s: a place stands on its own side" % what, walk(lua, west + z, (300.5, 110.0)).seconds * RUN < 12 and walk(lua, east + z, (303.9, 110.0)).seconds * RUN < 12)
    # deep water; a shelf half a yard under it (waded) up to sample 98 along x; a deck 0.9 yards over it from sample
    # 98 on along x and along y. The cell of samples 96 to 99 each way holds shelf, open water, water under the
    # deck and the deck: its walk passes under the deck and onto it, so the deck there is a surface of its own
    # that the cell's other steps to inside the cell, from the shelf's samples 97 to the deck's 98
    pier = tw.Flat(lambda x, y: -10.0).water(0.0).quad((60, 90, -0.5), (98 * ss, 90, -0.5), (98 * ss, 140, -0.5), (60, 140, -0.5)).quad(
        (98 * ss, 98 * ss, 0.9), (130, 98 * ss, 0.9), (130, 140, 0.9), (98 * ss, 140, 0.9))
    lua, lv = maps({(31, 31): pier})
    check("a deck over water: its corner's cell holds a step between its two surfaces", (lv[31, 31]["walks"][:, 1] >= 2).any())
    a, b = (97.4 * ss, 98.6 * ss, -0.5), (98.7 * ss, 98.3 * ss, 0.9)
    job = walk(lua, a, b)
    check("a deck over water: onto it from the shelf inside the cell, straight, no cell further as Dijkstra's (%s)" % job.searched,
          job.seconds is not None and job.searched == 0 and dijkstra_seconds(lv, a, b) < 1e-9 and path_of(job) == [a[:2], b[:2]])
    back = walk(lua, b, a)
    check("a deck over water: off it onto the shelf the same way back (%s s of cells)" % back.searched,
          back.seconds is not None and back.searched == 0 and path_of(back) == [b[:2], a[:2]])
    check("a deck over water: no sight from the shelf to the water under it (the deck is in the body's way), sight to the deck over that water",
          sees(lua, a, (98.7 * ss, 98.3 * ss), on=0) is False and sees(lua, a, (98.7 * ss, 98.3 * ss), on=1) is True)
    a, b = (80.0, 95.0, 0.0), (120.0, 120.0, 0.0)
    # a ramp from the ground up to a deck 4 yards over it, the ground going on under both: a leg up the ramp and
    # along the deck, looked along from the ground beside the ramp's foot. The lines to the leg's far points come
    # to their samples on the ground under the deck, not on the deck: the furthest in sight is where the line
    # still steps onto the ramp from its side (the ramp no higher there than a jump), not the leg's start
    ramp = tw.Flat().quad((100, 100, 0), (110, 100, 4), (110, 110, 4), (100, 110, 0)).quad((110, 100, 4), (140, 100, 4), (140, 110, 4), (110, 110, 4))
    ramped, _ = maps({(31, 31): ramp})
    up = walk(ramped, (95.0, 105.0, 0.0), (130.0, 105.0, 4.0))
    pts = list(up.path.values()) if up.path else []
    check("a ramp to a deck: one straight leg up it", len(pts) == 2)
    if len(pts) == 2:
        t = furthest(ramped, (97.0, 95.0), pts[0], pts[1])
        check("a leg whose far part lies over the ground a line comes to: the furthest point in sight is the last the line steps onto from the ramp's side (%s)" % (t and t[0],),
              t is not False and 0.3 < t[0] < 0.6)
        check("the same look in slices", t is not False and tuple(furthest(ramped, (97.0, 95.0), pts[0], pts[1], every=2)[:3]) == tuple(t[:3]))
    check("a deck over water: under it by the water, to the place's own height", walk(lua, a, b).seconds is not None)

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
            follow({(31, 31): tw.Flat(lambda x, y, h=high: h if x > 200.01 else 0.0)}, top, foot, "the arrow down a cliff")
    # a floor 6 yards up from sample 196 on (x), a bank too steep to stand on from its edge down to the ground: the
    # edge's samples drop to the ground's sample 191. From a place in the drop's top sample to one in its landing's
    ledge = tw.Flat().quad((196 * ss, -5, 6), (240, -5, 6), (240, TILE + 5, 6), (196 * ss, TILE + 5, 6)).quad((192 * ss, -5, 0), (196 * ss, -5, 6), (196 * ss, TILE + 5, 6), (192 * ss, TILE + 5, 0))
    lua, lv = maps({(31, 31): ledge})
    a, b = (196.4 * ss, 97.3 * ss, 6.0), (191.6 * ss, 97.8 * ss)
    over = walk(lua, a, b)
    check("a drop between the places themselves takes its stretch at run speed, never under the straight line's (%s s)" % over.seconds,
          over.seconds is not None and abs(over.seconds * RUN - math.dist(a[:2], b)) < 1e-6 and [q.drop for q in over.path.values()] == [None, True])
    way = list(walk(lua, (220.0, 100.0, 6.0), (191.5 * ss, 96.3 * ss)).path.values())
    check("a way that ends where its drop lands says so of its end, the drop's top the middle of the sample it leaves (%s)" % [(q.x, q.y, q.drop) for q in way],
          len(way) == 3 and way[2].drop is True and (way[2].x, way[2].y) == (191.5 * ss, 96.3 * ss) and way[1].drop is None
          and abs(way[1].x - 196.5 * ss) < 1e-9 and abs(way[1].y - 96.5 * ss) < 1e-9)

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
        held = lv[31, 31]["held"].astype(np.int64)
        both = np.zeros(16384, np.int64)
        np.bitwise_or.at(both, lv[31, 31]["cell"], held)
        check("walls %d: every sample one surface at most" % trial, sum(bin(v).count("1") for v in held.tolist()) == sum(bin(v).count("1") for v in both.tolist()))
        for _ in range(6):
            a = (rnd.uniform(10, TILE - 10), rnd.uniform(10, TILE - 10))
            b = (rnd.uniform(10, TILE - 10), rnd.uniform(10, TILE - 10))
            job = walk(lua, a, b)
            want = dijkstra_seconds(lv, a, b)
            check("walls %d: the search's seconds are Dijkstra's (%s, %s)" % (trial, job.searched, want), same(job.searched, want))
            if job.seconds is not None:
                p = path_of(job)
                check("walls %d: each leg in sight, sliced too" % trial, all(sees(lua, p[i], p[i + 1]) and sees(lua, p[i], p[i + 1], every=2) for i in range(len(p) - 1)))
                check("walls %d: a way no shorter than the straight line, its seconds its legs'" % trial,
                      length(p) >= math.dist(a, b) - 1e-6 and abs(length(p) - job.seconds * RUN) < 1e-6)
                check("walls %d: no longer than its cells' walk" % trial, job.seconds <= job.searched + 2 * cs / RUN)
                furthest_held(lua, rnd, job, a, "walls %d" % trial, True)
        for _ in range(2):
            a = (rnd.uniform(10, TILE - 10), rnd.uniform(10, TILE - 10))
            b = (rnd.uniform(10, TILE - 10), rnd.uniform(10, TILE - 10))
            if walk(lua, a, b).seconds is not None:
                follow({(31, 31): f}, a, b, "the arrow among walls %d" % trial, exact=True)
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
    check("heights: without one, from whichever surface of the sample", walk(lua, mid, away).seconds is not None)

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

    # 14: a lake of x from 150 to 350 and y from 150 to 250, its banks one yard down in two (waded, then swum from
    # about 5 yards in), between two places on its shores
    def bed(x, y):
        d = min(x - 150, 350 - x, y - 150, 250 - y)
        return 1.0 if d <= 0 else max(1.0 - 0.5 * d, -10.0)
    lua, lv = maps({(31, 31): wet(tw.Flat(bed), bed)})
    a, b = (140.0, 200.0), (360.0, 200.0)
    fast = walk(lua, a, b, speeds=(14.0, SWIM))
    p = path_of(fast)
    check("a lake, run 14 and swim 4.72: the way runs round it (%s s; the search's %s s, the swim across over %.1f s; %s)"
          % (fast.seconds, fast.searched, 180 / SWIM, p),
          p is not None and fast.seconds <= fast.searched + 2 * cs / 14.0 < 0.75 * 180 / SWIM
          and not any(170 < x < 330 and 170 < y < 230 for x, y in p))
    check("a lake, run 14 and swim 4.72: the search's seconds are Dijkstra's",
          same(fast.searched, dijkstra_seconds(lv, a, b, 14.0, SWIM)))
    even = walk(lua, a, b, speeds=(7.0, 7.0))
    check("a lake, run and swim alike: straight across (%s)" % path_of(even),
          path_of(even) == [a, b] and abs(even.seconds - math.dist(a, b) / 7.0) < 1e-6 and same(even.searched, dijkstra_seconds(lv, a, b, 7.0, 7.0)))
    check("a lake: the swim across is the fewer cells (%s s of cells across at speeds alike, %s round at 14)" % (even.searched, fast.searched),
          even.searched * 7.0 < fast.searched * 14.0 - 4 * cs)

    # a shelf waded (half a yard under the water) up to the cells' edge x = 300, deep water past it; a wall along
    # that edge but for two doors, the samples of y from 240 to 241 and from 243 to 244 (the first and the last
    # of their cell's four). From the shelf's sample by one door to the water's by the other the samples are as
    # many through either door: through the nearer one the three along the wall are swum, through the further run
    lo, hi = 240 * ss, 244 * ss
    doors = tw.Flat(lambda x, y: -10.0).water(0.0).quad((200, 180, -0.5), (300, 180, -0.5), (300, 320, -0.5), (200, 320, -0.5))
    for y0_, y1_ in ((170, lo), (lo + ss, hi - ss), (hi, 330)):
        doors.quad((300.0, y0_, -12), (300.0, y1_, -12), (300.0, y1_, 5), (300.0, y0_, 5))
    lua, lv = maps({(31, 31): doors})
    for near, far in ((lo + 0.5 * ss, hi - 0.5 * ss), (hi - 0.5 * ss, lo + 0.5 * ss)):
        a, b = (300.0 - 3.5 * ss, near, -0.5), (300.0 + 3.5 * ss, far, 0.0)
        for u, v in ((a, b), (b, a)):
            job = walk(lua, u, v, speeds=(14.0, SWIM))
            p = path_of(job)
            over = [p[i][1] + (p[i + 1][1] - p[i][1]) * (300.0 - p[i][0]) / (p[i + 1][0] - p[i][0]) for i in range(len(p) - 1)
                    if (p[i][0] - 300.0) * (p[i + 1][0] - 300.0) < 0] if p else []
            check("two doors between a shelf and deep water: the way is through the door by the water's place, the samples along the wall run (%s, over at %s)" % (p, over),
                  len(over) == 1 and abs(over[0] - far) < 0.5 * ss)

    # 15: ponds, walls and a terrace 8 yards up (x past 400: down it by its drops) at random
    rnd = random.Random(9)
    swum = dropped = found = 0
    for trial in range(2):
        ponds = [(rnd.uniform(60, 340), rnd.uniform(60, TILE - 60), rnd.uniform(15, 50)) for _ in range(8)]

        def ground(x, y, ponds=ponds):
            z = 9.0 if x > 400.01 else 1.0
            for px, py, r in ponds:
                d = r - math.hypot(x - px, y - py)
                if d > 0:
                    z = min(z, 1.0 - 0.5 * d)
            return max(z, -10.0)
        f = wet(tw.Flat(ground), ground)
        for _ in range(10):
            x, y = rnd.uniform(20, 380), rnd.uniform(20, TILE - 20)
            ang = rnd.uniform(0, math.pi)
            L = rnd.uniform(20, 80)
            dx, dy = math.cos(ang) * L / 2, math.sin(ang) * L / 2
            f.quad((x - dx, y - dy, -12), (x + dx, y + dy, -12), (x + dx, y + dy, 6), (x - dx, y - dy, 6))
        lua, lv = maps({(31, 31): f})
        for n in range(16):
            a = (rnd.uniform(410, TILE - 10) if n % 2 else rnd.uniform(10, 390), rnd.uniform(10, TILE - 10))
            b = (rnd.uniform(10, 390), rnd.uniform(10, TILE - 10))
            run, swim = ((7.0, SWIM), (14.0, SWIM), (4.0, 9.0), (7.0, 7.0))[n % 4]
            job = walk(lua, a, b, speeds=(run, swim))
            want = dijkstra_seconds(lv, a, b, run, swim)
            check("ponds %d: the search's seconds are Dijkstra's at run %s and swim %s (%s, %s)" % (trial, run, swim, job.searched, want), same(job.searched, want))
            if job.seconds is None:
                continue
            found += 1
            p = path_of(job)
            check("ponds %d: no way under its straight line at the faster speed (%s s, the line %s s at run %s and swim %s)"
                  % (trial, job.seconds, math.dist(a, b) / max(run, swim), run, swim), job.seconds >= math.dist(a, b) / max(run, swim) - 1e-9)
            check("ponds %d: a way's seconds between its length's at the two speeds" % trial,
                  length(p) / max(run, swim) - 1e-9 <= job.seconds <= length(p) / min(run, swim) + 1e-9)
            swum += job.seconds > length(p) / run + 1e-6 if run > swim else job.seconds < length(p) / run - 1e-6
            dropped += any(q.drop for q in job.path.values())
    check("ponds: ways found, some swum and some down the terrace (%d, %d, %d)" % (found, swum, dropped), found >= 16 and swum >= 4 and dropped >= 4)

    # 16: two tiles of walls, nothing of them loaded yet
    rnd = random.Random(16)
    flats = {(31, 31): tw.Flat(lambda x, y: 0.0), (31, 30): tw.Flat(lambda x, y: 0.0, TILE, 0.0)}
    for (tx, ty), f in flats.items():
        for _ in range(20):
            x, y = (31 - ty) * TILE + rnd.uniform(20, TILE - 20), rnd.uniform(20, TILE - 20)
            ang = rnd.uniform(0, math.pi)
            L = rnd.uniform(20, 120)
            dx, dy = math.cos(ang) * L / 2, math.sin(ang) * L / 2
            f.quad((x - dx, y - dy, -1), (x + dx, y + dy, -1), (x + dx, y + dy, 6), (x - dx, y - dy, 6))
    lua, lv = maps(flats)
    place = lambda p: lua.table(c=1, x=p[0], y=p[1])
    job, most, loads = lua.eval("worked")(place((60.0, 80.0)), place((TILE + 470.0, 450.0)))
    check("work between two askings: a walk over two tiles found (%s s), no more than %d instructions (%d), one load or inflate at most (%d)"
          % (job.seconds, WORK, most, loads), job.seconds is not None and most <= WORK and loads == 1)
    # T.Sight and T.Furthest on unloaded tiles over two tiles
    lua_s, _ = maps(flats)
    s_ok, s_most, s_loads = lua_s.eval("workedSight")(lua_s.table(c=1, x=60.0, y=80.0), lua_s.table(x=TILE + 470.0, y=450.0))
    check("work between two askings (T.Sight): no more than %d instructions (%d), one load or inflate at most (%d)"
          % (WORK, s_most, s_loads), s_ok in (True, False) and s_most <= WORK and s_loads <= 1)
    lua_f, _ = maps(flats)
    f_ok, f_most, f_loads = lua_f.eval("workedFurthest")(lua_f.table(c=1, x=60.0, y=80.0), lua_f.table(x=100.0, y=100.0), lua_f.table(x=TILE + 400.0, y=400.0))
    check("work between two askings (T.Furthest, two tiles): no more than %d instructions (%d), one load or inflate at most (%d)"
          % (WORK, f_most, f_loads), f_ok is not None and f_most <= WORK and f_loads <= 1)
    # T.Furthest on a long leg behind a long wall: exercises both the leg march and many short turn-back rays
    long_wall = tw.Flat(lambda x, y: 0.0).quad((30, 198 * ss, -1), (480, 198 * ss, -1), (480, 198 * ss, 6), (30, 198 * ss, 6))
    lua_w, _ = maps({(31, 31): long_wall})
    fw_ok, fw_most, fw_loads = lua_w.eval("workedFurthest")(lua_w.table(c=1, x=260.0, y=192.5 * ss), lua_w.table(x=50.0, y=198.5 * ss), lua_w.table(x=470.0, y=198.5 * ss))
    check("work between two askings (T.Furthest, long wall turn-backs): no sight (%s), no more than %d instructions (%d), one load or inflate at most (%d)"
          % (fw_ok, WORK, fw_most, fw_loads), fw_ok is False and fw_most <= WORK and fw_loads <= 1)

    # 17: ground some yards up past x = 200 (12: down to the rest by its drops; 20: no way down), a floor 20 yards
    # over a patch of it that nothing leads to: a goal under that floor, with no height, may be on either
    asked = []
    for high in (12.0, 20.0):
        roofed = tw.Flat(lambda x, y, h=high: h if x > 200.01 else 0.0).quad((300, 100, high + 20), (340, 100, high + 20), (340, 140, high + 20), (300, 140, high + 20))
        lua, lv = maps({(31, 31): roofed})
        a, b = (280.0, 120.0, high), (320.0, 120.0)
        walk(lua, a, b)
        blind, known = walk(lua, a, b), walk(lua, a, b + (high,))
        check("a goal under a floor no walk reaches, the ground %d yards up: the way to the ground under it, more() asked as often as with the ground's height given (%s and %s)"
              % (high, blind.asked, known.asked), blind.seconds is not None and blind.seconds == known.seconds and blind.asked == known.asked)
        check("a goal on a floor no walk reaches: no way", walk(lua, a, b + (high + 20,)).seconds is None)
        asked.append(blind.asked)
    check("a goal under a floor no walk reaches: more() asked as often where the ground drops to lower ground as where it does not (%s)" % asked, asked[0] == asked[1])

    # 18: twenty tiles of one surface each beside the walk's two: a look at each, at every fortieth asking of the
    # walk's more(), fills the reader's keep with them, and the collector then runs
    bare = [(k, 5) for k in range(20)]
    lua, lv = maps({(31, 31): tw.Flat(lambda x, y: 1.0), (31, 30): tw.Flat(lambda x, y: 1.0, TILE, 0.0)}, bare=bare)
    elsewhere = lua.table_from([lua.table(c=1, x=at(*key)[0] + 1.0, y=at(*key)[1] + 1.0) for key in bare])
    job, asked, south, north = lua.eval("""function(from, to, elsewhere)
        local G = WC.Travel.Game
        local inflate, n, times = G.Inflate, 0, {}
        G.Inflate = function(s) times[s] = (times[s] or 0) + 1 return inflate(s) end
        local job = WC.Travel.Walk(from, to, { run = 7, swim = 4.72 })
        local always = function() return true end
        while not job.Step(function()
            n = n + 1
            if n % 40 == 0 then
                for _, p in ipairs(elsewhere) do
                    local s
                    repeat s = WC.Travel.Sight(p, p, always) until s ~= nil
                    assert(s == true)
                end
                collectgarbage()
            end
            return true
        end) do end
        local tiles = WC.Travel.Maps[1].tiles
        return job, n, times[tiles[31 * 64 + 31]], times[tiles[30 * 64 + 31]]
    end""")(lua.table(c=1, x=400.0, y=100.0), lua.table(c=1, x=TILE + 100.0, y=250.0), elsewhere)
    check("a walk while looks elsewhere fill the reader's keep: found (%s s, more() asked %d times), each of its tiles inflated once (%s, %s)"
          % (job.seconds, asked, south, north), job.seconds is not None and asked >= 80 and (south, north) == (1, 1))

    for f in FAILS:
        print("FAILED: " + f)
    print("walk: %s" % ("ok" if not FAILS else "%d problems" % len(FAILS)))
    sys.exit(1 if FAILS else 0)


if __name__ == "__main__":
    main()
