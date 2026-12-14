"""Our walking mesh's rules (tools/nav: rcbake.cpp, bake.py, mesh.py, pack.py) on scenes made here, and its bytes as
Travel's Walk.lua reads them.

    python tools/guard.py tools/test_walkmaps.py        (needs numpy, scipy, lupa and MSVC to build rcbake: the developers' PC)

Each scene is one ADT's triangles (tx = ty = 31: world x and y from 0 to 533; the ADT beside it where said), baked by
rcbake as the maps are, joined by mesh.py and packed by pack.py:
  1. flat ground: one component of ground polygons over the whole ADT; a polygon's height is the ground's (a
     polygon's height is its vertices', on the contours of its region: what lies inside is not seen)
  2. the slope limit: ground at 45 degrees is walked, at 55 it is not; a 55 degree bank no higher than a fall
     drops one way to its foot, never up
  3. a hole in the ground is no polygon
  4. a wall parts the ground into two components; a door in it joins them when wider than a body (1.3 yd), not
     when narrower (0.8 yd)
  5. a floor over the ground is a second layer, dropping to the ground at its edges, never joined to it; a
     ceiling lower than a body takes the ground under it; a floor's underside (facing down) is no floor
  6. water: deeper than a swim it is a water polygon, shallower it is ground, magma is nothing
  7. two ADTs side by side: their seams join them into one component (the same seams in Python and Lua), the
     ground of each where it is
  8. reach: a fixed place's component walked to, a component only a drop leads to dropped to, one behind a wall
     neither; the Compendium's reach from a player's point (T.Reach) adds the walled one
  9. the bytes: pack.unpack_tile gives back what tile_bytes packed; Walk.lua reads every vertex, polygon,
     component, neighbour (mesh.py's: Recast's and the weld's, with the edge it is across) and drop (the takeoff where pack.takeoff
     puts it, the landing's cell and polygon); T.GroundRead's kinds, spread and floors are those worked out here
     from the polygons (a cell holds a polygon where the polygon holds one of its 4 x 4 sample points), whole and
     in slices. Interleaved creature and terrain reads sample each polygon once, including a new reach
     (3: no walk gets there); the Compendium's Sources.lua reads the cells through it
  10. the shipped maps (addon/WowCompanion_Walk*): ADTs at random read in Lua as unpack_tile reads them, their
     GroundRead in slices, and the map's part (reach, drops, parts) unpacked
"""
import base64
import math
import os
import random
import sys
import zlib

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "nav"))
sys.path.insert(0, HERE)
import bake  # noqa: E402  (imports guard)
import luagame  # noqa: E402
import mesh  # noqa: E402
import pack  # noqa: E402
from geometry import TILE, WATER, MAGMA  # noqa: E402

ROOT = os.path.dirname(HERE)
problems = []


def check(what, ok):
    print(("ok   " if ok else "FAIL ") + what, flush=True)
    if not ok:
        problems.append(what)


# -- scenes --------------------------------------------------------------------------------------------------------

def quad(a, b, c, d):
    """Two triangles a b c, a c d (x, y, z): counter-clockwise seen from above faces up."""
    return [np.array([a, b, c], float), np.array([a, c, d], float)]


def ground(z=0.0, x0=-20.0, x1=TILE + 20, y0=-20.0, y1=TILE + 20, skip=None, step=16.0, ox=0.0, oy=0.0):
    out = []
    for x in np.arange(x0, x1, step):
        for y in np.arange(y0, y1, step):
            if skip and skip(x + step / 2, y + step / 2):
                continue
            out += quad((ox + x, oy + y, z), (ox + x + step, oy + y, z), (ox + x + step, oy + y + step, z), (ox + x, oy + y + step, z))
    return out


def wall(x, y0, y1, z0, z1):
    """An upright wall along y at x, both faces."""
    return quad((x, y0, z0), (x, y1, z0), (x, y1, z1), (x, y0, z1)) + quad((x, y0, z0), (x, y0, z1), (x, y1, z1), (x, y1, z0))


def wall_x(y, x0, x1, z0, z1):
    return quad((x0, y, z0), (x1, y, z0), (x1, y, z1), (x0, y, z1)) + quad((x0, y, z0), (x0, y, z1), (x1, y, z1), (x1, y, z0))


def slab(x0, x1, y0, y1, top, bottom, under=True):
    """A box: top faces up, bottom faces down, four sides."""
    t = quad((x0, y0, top), (x1, y0, top), (x1, y1, top), (x0, y1, top))
    b = quad((x0, y0, bottom), (x0, y1, bottom), (x1, y1, bottom), (x1, y0, bottom)) if under else []
    return t + b + wall(x0, y0, y1, bottom, top) + wall(x1, y0, y1, bottom, top) + wall_x(y0, x0, x1, bottom, top) + wall_x(y1, x0, x1, bottom, top)


def ramp(x0, x1, y0, y1, z0, z1):
    """Ground rising along x from z0 at x0 to z1 at x1."""
    return quad((x0, y0, z0), (x1, y0, z1), (x1, y1, z1), (x0, y1, z0))


def baked(tris, liquids=(), x0=0.0, y0=0.0):
    """rcbake's tile of a scene (world triangles; liquids [(x0, x1, y0, y1, z, kind)]) in the ADT whose least corner
    is x0, y0, as bake.inputs feeds the client's."""
    T = np.array(tris, float).reshape(-1, 3, 3)
    n = np.cross(T[:, 1] - T[:, 0], T[:, 2] - T[:, 0])
    L = np.linalg.norm(n, axis=1)
    T, n, L = T[L > 0], n[L > 0], L[L > 0]
    area = np.where(n[:, 2] >= np.cos(np.radians(bake.SLOPE)) * L, bake.A_GROUND, 0).astype(np.uint8)
    Q, K = [], []
    for a0, a1, b0, b1, z, k in liquids:
        for t in quad((a0, b0, z), (a1, b0, z), (a1, b1, z), (a0, b1, z)):
            Q.append(t)
            K.append(k)
    Q = np.array(Q, float).reshape(-1, 3, 3)
    K = np.array(K, np.uint8)
    swim = Q[K == WATER].copy()
    swim[:, :, 2] -= bake.SWIM
    return bake.run(np.concatenate([T, swim]), np.concatenate([area, np.full(len(swim), bake.A_WATER, np.uint8)]),
                    Q, K, np.full(len(Q), -1e9), x0, y0)[0]


def joined(scenes, seeds=()):
    """scenes {(tx, ty): (triangles, liquids)} baked and joined."""
    subs = {}
    for (tx, ty), (tris, liq) in scenes.items():
        cx, cy = (32 - ty) * TILE, (32 - tx) * TILE
        subs[tx, ty] = baked(tris, liq, cx - TILE, cy - TILE)
    return mesh.joined(subs, list(seeds), log=lambda *_: None)


def one(tris, liquids=(), seeds=()):
    return joined({(31, 31): (tris, liquids)}, seeds)


def at(M, x, y, z=None):
    """The global polygons standing at world x, y (mesh.locate)."""
    return mesh.locate(M, x, y, z)


def comp(M, x, y, z=None):
    return {int(M.comp[g]) for g in at(M, x, y, z)}


def height(M, x, y):
    """The heights (yards) of the polygons holding world x, y."""
    tx, ty = int(32 - y // TILE) - 1, int(32 - x // TILE) - 1
    A = M.adts[tx, ty]
    held = A.holding(np.array([(y - A.y0) / mesh.CS]), np.array([(x - A.x0) / mesh.CS]))[0]
    return sorted((A.base + h) * mesh.CH for _, h in held)


def drops_from(M, x0, x1, y0, y1):
    """The drops whose takeoff is in the world box: [(takeoff global polygon, landing global polygon)]."""
    out = []
    for row in M.drops:
        ki, poly, li, lpoly = int(row[0]), int(row[1]), int(row[5]), int(row[6])
        k = M.keys[ki]
        A = M.adts[k]
        v = A.verts[A.poly[poly, :A.count[poly]]]
        x, y = A.x0 + v[:, 2].mean() * mesh.CS, A.y0 + v[:, 0].mean() * mesh.CS
        if x0 <= x <= x1 and y0 <= y <= y1:
            out.append((int(M.offset[ki] + poly), int(M.offset[li] + lpoly)))
    return out


# -- the Lua reader ------------------------------------------------------------------------------------------------

def lua_maps(maps, slice_items=None):
    """A Lua runtime with Travel's Walk.lua and the Compendium's Sources.lua over packed maps ({map id: (tiles,
    head)}): T.Maps filled as the maps' addons would, each map's part loaded at once."""
    lua = luagame.runtime()
    lua.execute(luagame.ENCODING)
    lua.execute("WC = {} WC.Travel = {} HarvestChecklist = { Game = { AddOnExists = function() return true end, LoadAddOn = function() end } }")
    lua.execute("InCombatLockdown = function() return false end local t = 0 debugprofilestop = function() t = t + 0.01 return t end")
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Travel", "Walk.lua"), encoding="utf-8").read())
    lua.execute("""
local T = WC.Travel
T.Game.AddOnExists = function(n) return MAPS_HAVE[n] == true end
T.Game.LoadAddOn = function(n) return true end
T.Game.Inflate = function(s) return C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(s), 1) end
MAPS_HAVE = {}
""")
    g = lua.globals()
    for m, (tiles, head) in maps.items():
        which = np.zeros(4096, np.uint8)
        t = lua.table()
        for (tx, ty), s in tiles.items():
            which[ty * 64 + tx] = 1
            t[ty * 64 + tx] = s
        g.WC.Travel.Maps[m] = lua.table_from({"reach": head["reach"], "drops": head["drops"],
                                              "parts": pack.text(which.tobytes()), "marks": head["marks"], "tiles": t})
        g.MAPS_HAVE["WowCompanion_Walk%d" % m] = True
    S = lua.execute(open(os.path.join(ROOT, "addon", "Harvest_Checklist", "Sources.lua"), encoding="utf-8").read() + "\nreturn HarvestChecklist.Sources")
    return lua, S


READ_ADT = r"""
return function(inst, key)
	local T = WC.Travel
	while T.WalkMaps(inst) == true do end
	local hold = {}
	local A
	repeat A = T.Mesh.adt(inst, T.Maps[inst], key, hold) until A ~= nil
	return A
end
"""


def lua_adt(lua, inst, key):
    return lua.execute(READ_ADT)(inst, key)


def ground_read(lua, inst, key, budget=None, reach=None):
    """T.GroundRead of an ADT through the Lua, in slices of budget more() askings when given: (kinds, spread, floors)."""
    f = lua.eval("""function(inst, key, budget, reach)
	local T = WC.Travel
	local job
	repeat job = T.GroundRead(inst, key, reach) until job ~= true
	if type(job) ~= "table" then return job end
	local n = 0
	repeat
		local left = budget
		local ok = job.Step(budget and function() left = left - 1 return left > 0 end or nil)
		n = n + 1
	until ok ~= false
	local floors = {}
	for cell, list in pairs(job.floors) do floors[cell] = list end
	return job.kinds, job.spread, floors, n
end""")
    k, s, fl, n = f(inst, key, budget, reach)
    floors = {int(c) - 1: [float(v) for v in fl[c].values()] for c in fl.keys()}
    return np.frombuffer(luagame._raw(k), np.uint8), np.frombuffer(luagame._raw(s), np.uint8), floors, n


def same_cells(a, b, what):
    ka, sa, fa = a
    kb, sb, fb = b[:3]
    ok = np.array_equal(ka, kb) and np.array_equal(sa, sb) and set(fa) == set(fb) and all(
        np.allclose(fa[c], fb[c]) for c in fa)
    if not ok:
        bad = np.flatnonzero((ka != kb) | (sa != sb))
        print("   kinds/spread differ at %d cells, e.g. %s; floors %d vs %d" % (len(bad), bad[:5], len(fa), len(fb)))
    check(what, ok)


# -- the cases -----------------------------------------------------------------------------------------------------

def scenes():
    # 1 flat ground
    M = one(ground(0.0))
    A = M.adts[31, 31]
    check("1 flat ground: one component of ground polygons over the whole ADT",
          A.m > 0 and len(set(M.comp.tolist())) == 1 and (A.area == bake.A_GROUND).all() and
          all(at(M, x, y) for x, y in ((5, 5), (266, 266), (528, 528), (5, 528))))
    check("1 a polygon's height is the ground's", all(abs(h) <= mesh.CH for h in height(M, 100, 100)))

    # 2 slopes: 45 walked, 55 not, a bank drops one way
    # (the ground's quads are 16 yd from x = -20: 108 and 316 are on their lines)
    s45 = ground(0.0, x1=108) + ramp(108, 316, -20, TILE + 20, 0, 208) + ground(208.0, x0=316)
    M = one(s45)
    check("2 ground at 45 degrees is walked", bool(at(M, 200, 200)) and len(comp(M, 50, 200) | comp(M, 200, 200)) == 1)
    stacked = one(s45 + slab(180, 220, 180, 220, 125, 124))
    lua, _ = lua_maps({1: pack.pack(stacked)})
    lua.execute("""
        local T = WC.Travel
        local hold = {}
        local at, why = T.Locate(1,200,200)
        assert(not at and why == "unread")
        while not T.Load(1,200,200,hold) do end
        at, why = T.Locate(1,200,200)
        assert(not at and why == "floors")
        local ramp = assert(T.Locate(1,200,200,92))
        local roof = assert(T.Locate(1,200,200,125,ramp))
        assert(ramp.p ~= roof.p and not T.Locate(1,200,200,40,roof))
        local w = T.Walk(ramp,{c=1,x=800,y=200},{run=7,swim=4.72})
        while not w.Step() do end
        assert(w.reason == "no destination walking tile", tostring(w.reason))
    """)
    check("2 overlapping ramp and roof use local height, missing tile stays distinct", True)
    rise = math.tan(math.radians(55))
    bank = ground(10 * rise, x1=108) + ramp(108, 118, -20, TILE + 20, 10 * rise, 0) + ground(0.0, x0=118)
    M = one(bank)
    top, foot = comp(M, 50, 200), comp(M, 200, 200)
    check("2 a 55 degree bank is no ground", not at(M, 113, 200))
    check("2 the bank's top and foot are apart, the top dropping to the foot, never up", top and foot and not top & foot and
          any((int(M.comp[a]), int(M.comp[b])) == (min(top), min(foot)) for a, b in drops_from(M, 0, 118, 0, TILE)) and
          not any(int(M.comp[a]) in foot and int(M.comp[b]) in top for a, b in drops_from(M, 0, TILE, 0, TILE)))

    # 3 a hole
    M = one(ground(0.0, skip=lambda x, y: 200 <= x < 232 and 200 <= y < 232))
    check("3 a hole in the ground is no polygon", not at(M, 216, 216) and bool(at(M, 180, 216)))

    # 4 walls and doors
    for door, through in ((0.8, False), (1.3, True), (3.0, True)):
        y0 = 260.0
        tris = ground(0.0) + wall(250.0, -20, y0, 0, 6) + wall(250.0, y0 + door, TILE + 20, 0, 6)
        M = one(tris)
        joined_ = len(comp(M, 200, 260) | comp(M, 300, 260)) == 1
        check("4 a door %.1f yd wide %s" % (door, "joins the ground" if through else "is shut"), joined_ == through)

    # 5 a floor over the ground
    tris = ground(0.0) + slab(200, 260, 200, 260, 6.0, 5.0)
    M = one(tris)
    hs = height(M, 230, 230)
    check("5 a floor over the ground is a second layer", len(hs) == 2 and abs(hs[1] - 6.0) <= 0.5)
    up, down = comp(M, 230, 230, 6.0), comp(M, 150, 150)
    check("5 the floor drops to the ground at its edges and is never joined to it",
          up and down and not up & down and any(int(M.comp[a]) in up and int(M.comp[b]) in down for a, b in drops_from(M, 195, 265, 195, 265)))
    low = ground(0.0) + slab(200, 260, 200, 260, 1.8, 1.7)
    M = one(low)
    check("5 a ceiling lower than a body takes the ground under it", len(height(M, 230, 230)) == 1 and
          height(M, 230, 230)[0] > 1.5)
    under = ground(0.0) + quad((200, 200, 5), (200, 260, 5), (260, 260, 5), (260, 200, 5))
    M = one(under)
    check("5 a floor's underside is no floor", len(height(M, 230, 230)) == 1)

    # 6 water
    inside = lambda x, y: 204 <= x < 300 and 204 <= y < 300
    pond = ground(-5.0, skip=lambda x, y: not inside(x, y)) + ground(0.0, skip=inside)
    M = one(pond, [(204, 300, 204, 300, 0.0, WATER)])
    g = at(M, 250, 250)
    # (a polygon's height is its vertices': a pond's are on its shore)
    check("6 water deeper than a swim is a water polygon", len(g) == 1 and M.adts[31, 31].area[g[0]] == bake.A_WATER)
    shallow = ground(-1.0, skip=lambda x, y: not inside(x, y)) + ground(0.0, skip=inside)
    M = one(shallow, [(204, 300, 204, 300, 0.0, WATER)])
    g = at(M, 250, 250)
    check("6 shallower than a swim it is ground", len(g) >= 1 and all(M.adts[31, 31].area[q] == bake.A_GROUND for q in g))
    M = one(pond, [(204, 300, 204, 300, 0.0, MAGMA)])
    check("6 magma is nothing", not at(M, 250, 250))

    # 7 two ADTs side by side (31, 31) and (30, 31), the second further along world y
    flat2 = {(31, 31): (ground(0.0, y1=TILE), ()), (30, 31): (ground(0.0, y0=0.0, oy=TILE), ())}
    M = joined(flat2)
    check("7 two ADTs side by side are one component by their seams",
          len(set(M.comp.tolist())) == 1 and sum(len(s) for s in M.seams.values()) > 0 and bool(at(M, 100, TILE + 100)))
    return M


def reach_cases():
    # 8 a fixed place's ground, a pit dropped into, ground behind a wall
    tris = ground(0.0, skip=lambda x, y: 300 <= x < 340 and 300 <= y < 340) + \
        ground(-8.0, x0=300, x1=340, y0=300, y1=340, step=4.0) + \
        wall(300, 300, 340, -8, 0) + wall(340, 300, 340, -8, 0) + wall_x(300, 300, 340, -8, 0) + wall_x(340, 300, 340, -8, 0) + \
        wall(100.0, -20, TILE + 20, 0, 20)
    M = one(tris, seeds=[(200.0, 200.0, 0.0)])
    r = lambda x, y, z=None: {int(M.reach[c]) for c in comp(M, x, y, z)}
    check("8 the fixed place's component is walked to", r(200, 200) == {mesh.WALK})
    check("8 a pit only a drop leads to is dropped to", r(320, 320) == {mesh.DROP})
    check("8 ground behind a wall is not reached", r(50, 200) == {0})
    return M


def bytes_cases(M_flat2, M_reach):
    # 9 the bytes, round trip
    for M in (M_flat2, M_reach):
        tiles, head = pack.pack(M)
        for k in M.keys:
            A = M.adts[k]
            v, P, po, turn = pack.order(A)
            u = pack.unpack_tile(pack.read_blob(tiles[k]), head["marks"])
            ok = np.array_equal(u["verts"], v) and np.array_equal(u["poly"], P) and \
                np.array_equal(u["water"], A.area[po] == bake.A_WATER) and u["base"] == A.base and \
                np.array_equal(u["nei"], pack.across(A, po, turn))
            check("9 unpack_tile gives back what tile_bytes packed (%d_%d, %d polygons, %d drops)" % (k + (A.m, len(u["drops"]))), ok)
    M = M_reach
    tiles, head = pack.pack(M)
    lua, S = lua_maps({1: (tiles, head)})

    def dataset(tiles):
        source = dict(pack.sources(1, tiles, head)[pack.addon(1)])["Map.lua"]
        return lua.execute("local WC = {Travel={Maps={}}}\n" + source + "return WC.Travel.Maps[1].dataset")

    check("9 dataset binds polygon numbers to the same tiles", dataset(tiles) == dataset(tiles.copy()) != dataset({}))
    key = 31 * 64 + 31
    A = M.adts[31, 31]
    v, P, po, turn = pack.order(A)
    L = lua_adt(lua, 1, key)
    nv, npl = int(L.nv), int(L.np)
    lv = np.array([[L.vx[i + 1], L.vh[i + 1] - L.base, L.vz[i + 1]] for i in range(nv)])
    check("9 Walk.lua reads every vertex", nv == len(v) and np.array_equal(lv, v))
    lp = np.full((npl, mesh.NVP), -1)
    for i in range(npl):
        for j in range(L.pn[i + 1]):
            lp[i, j] = L.pv[i * mesh.NVP + j + 1] - 1
    check("9 Walk.lua reads every polygon", npl == len(P) and np.array_equal(lp, P))
    number = np.cumsum(np.bincount(M.comp, minlength=len(M.reach)) > 0) - 1
    check("9 every polygon's component", all(L.pc[i + 1] == number[M.comp[M.offset[0] + po[i]]] for i in range(npl)))
    # neighbours: mesh.py's (Recast's and the weld's), renumbered, each with the edge it is there
    nei = pack.across(A, po, turn)
    good = True
    for i in range(npl):
        lua.globals().WC.Travel.Mesh.neighbours(L, i + 1)
        for j in range(A.count[po[i]]):
            q, r = nei[i, j]
            got, back = L.nb[i * mesh.NVP + j + 1], L.ne[i * mesh.NVP + j + 1]
            if (q < 0) != (got is None) or (q >= 0 and (q + 1 != got or r + 1 != back)):
                good = False
    check("9 every neighbour: mesh.py's, the polygon across each edge and its edge there", good)
    u = pack.unpack_tile(pack.read_blob(tiles[31, 31]), head["marks"])
    good = len(u["drops"]) == int(L.nd) and len(u["drops"]) > 0
    for i in range(npl):
        good = good and lua.globals().WC.Travel.Mesh.dropsOf(L, i + 1)
    for k, (poly, edge, slot, dx, dz, land, _) in enumerate(u["drops"], 1):
        tx, tz = pack.takeoff(v, P, poly, edge, slot)
        if abs(L.tx[k] - tx) > 1e-9 or abs(L.tz[k] - tz) > 1e-9 or L.lx[k] != math.floor(tx) + dx + 0.5 or \
                L.lz[k] != math.floor(tz) + dz + 0.5 or L.lq[k] != land + 1:
            good = False
    check("9 every drop: its takeoff where pack.takeoff puts it, its landing's cell and polygon", good)
    want = mesh.cells(A)
    # Count visits to the polygons in the sampler. Start the terrain read and suspend it;
    # the creature read must be able to finish the same tile while that caller is paused.
    resume = lua.eval("""function(A, key)
        local water, visits = A.pw, 0
        A.pw = setmetatable({}, { __index = function(_, p) visits = visits + 1 return water[p] end })
        local job = WC.Travel.GroundRead(1, key, { got = {} })
        assert(job.Step(function() return false end) == false)
        return function() while job.Step() == false do end return visits end
    end""")(L, key)
    got = ground_read(lua, 1, key, budget=3)
    same_cells(want, got, "9 ... read in slices (%d)" % got[3])
    check("9 ... slices were taken", got[3] > 10)
    check("9 interleaved reads sample each polygon once", resume() == npl)
    warm = ground_read(lua, 1, key, budget=1)
    same_cells(want, warm, "9 the kept tile answers the next creature read")
    check("9 the kept read is ready on its first step", warm[3] == 1)
    # with reach: the walled-off ground is 3, the pit (a drop's) and the fixed place's count
    handle = lua.eval("function() local r = WC.Travel.Reach(1, {}) while not r.Step() do end return r end")()
    walled = [p for p in range(A.m) if M.reach[M.comp[M.offset[0] + p]] == 0]
    reached = [p for p in range(A.m) if M.reach[M.comp[M.offset[0] + p]] > 0]
    kinds, spread, floors = mesh.cells(A, reached)
    kw = mesh.cells(A, walled)[0]
    kinds = np.where((kinds == 0) & (kw > 0), 3, kinds)
    same_cells((kinds, spread, floors), ground_read(lua, 1, key, reach=handle), "9 with reach: 3 where no walk gets to the cell")
    handle = lua.eval("function() local r = WC.Travel.Reach(1, { { x = 50, y = 200, z = 0 } }) while not r.Step() do end return r end")()
    kinds2 = ground_read(lua, 1, key, reach=handle)[0]
    cell = (50 * 1024 // 533 // 8) * 128 + 200 * 1024 // 533 // 8
    check("9 T.Reach from a player's point behind the wall reaches it", kinds2[int(cell)] == 1 and kinds[int(cell)] == 3)
    s = lua.eval("""function(S)
	local k, x0, y0, cs, C
	repeat k, x0, y0, cs, C = S.Ground(1, 100, 100, nil, debugprofilestop() + 5) until k ~= true
	return k, x0, y0, cs, C
end""")(S)
    check("9 the Compendium's Sources.lua reads them through it", s[0] is not None and luagame._raw(s[0]) == want[0].tobytes() and
          s[1] == 0 and s[2] == 0 and s[4] == 128)

    check("9 changing reach and asking the Compendium for ground never resample a polygon", resume() == npl)

    # seams: Lua's the same as Python's
    M = M_flat2
    tiles, head = pack.pack(M)
    lua, S = lua_maps({1: (tiles, head)})
    seams = lua.eval("""function(inst, key)
	local T = WC.Travel
	while T.WalkMaps(inst) == true do end
	local hold, A = {}, nil
	repeat A = T.Mesh.adt(inst, T.Maps[inst], key, hold) until A ~= nil
	local n = 0
	for _, list in pairs(A.seam) do n = n + #list end
	return n
end""")(1, 31 * 64 + 31)
    check("9 Walk.lua reads the seams mesh.py finds (%d)" % seams, seams == len(M.seams[(31, 31), 0]))


def shard_limits():
    head = dict(reach=pack.text(b""), drops=pack.text(b""), marks=0)
    assert pack.FILE == 393216
    def reject(tiles, field):
        try:
            pack.sources(1, tiles, head)
        except ValueError as e:
            assert field in str(e), e
        else:
            raise AssertionError(field)
    reject({(0, 0): "A" * pack.FILE}, "tile")
    blob = "A" * (pack.FILE // 2)
    reject({(k % 64, k // 64): blob for k in range(256)}, "255")
    head["places_raw"] = " " * pack.FILE
    reject({}, "header")


def repack(lua, m, header):
    original = lua.globals().WC.Travel.Maps[m]
    def blob(v):
        return v if isinstance(v, str) else [v[i] for i in range(1, len(v)+1)]
    tiles = {(key % 64, key // 64): blob(v) for key, v in original.tiles.items()}
    head = dict(reach=blob(original.reach), drops=blob(original.drops), marks=original.marks,
                places_raw=header.partition("\n")[2])
    files = pack.sources(m, tiles, head)
    main = pack.addon(m)
    lua.execute("WC.Travel.Maps={}")
    body = dict(files.pop(main))["Map.lua"]
    assert len(body.encode("ascii")) <= pack.FILE
    lua.execute(body)
    new = lua.globals().WC.Travel.Maps[m]
    assert new.dataset == original.dataset
    index = pack.read_blob(new.parts)
    sizes = []
    assert len(files) <= 255
    for i in range(1, len(files)+1):
        name = pack.addon(m, i)
        toc, text = (body for _, body in files[name])
        assert "## Group: WowCompanion\n" in toc and f"## Dependencies: {main}\n" in toc
        sizes.append(len(text.encode("ascii")))
        assert sizes[-1] <= pack.FILE
        lua.execute(text)
        for line in text.splitlines()[1:]:
            key = int(line.split("]")[0][2:])
            assert index[key] == i
            assert blob(new.tiles[key]) == tiles.pop((key % 64, key // 64))
    assert not tiles
    print(f"Walk{m}: {len(files)} parts, maximum {max(sizes)} bytes, digest {new.dataset}")



def shipped(each=4):
    # 10 the shipped maps
    root = os.path.join(ROOT, "addon")
    for m in (0, 1):
        main = os.path.join(root, "WowCompanion_Walk%d" % m)
        if not os.path.isdir(main):
            continue
        lua = luagame.runtime()
        lua.execute(luagame.ENCODING)
        lua.execute("WC = {} WC.Travel = {} InCombatLockdown = function() return false end")
        lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Travel", "Walk.lua"), encoding="utf-8").read())
        header = open(os.path.join(main, "Map.lua"), encoding="ascii").read()
        lua.execute(header)
        keys = []
        parts = sorted(d for d in os.listdir(root) if d.startswith("WowCompanion_Walk%d_" % m))
        for p in parts:
            body = open(os.path.join(root, p, "Tiles.lua"), "rb").read()
            lua.execute(body)
            for line in body.decode().splitlines()[1:]:
                k = line.split("=", 1)[0]
                keys.append(int(k[2:-1]))
        repack(lua, m, header)
        lua.execute("""
local T = WC.Travel
T.Game.AddOnExists = function() return true end
T.Game.LoadAddOn = function() return true end
T.Game.Inflate = function(s) return C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(s), 1) end
""")
        d = lua.eval("function(m) local T = WC.Travel local d repeat d = T.WalkMaps(m) until d ~= true return d end")(m)
        check("10 map %d's part unpacked (%d components, %d component drops)" % (m, len(luagame._raw(d.fixed)), int(d.dropCount)),
              d is not None and len(luagame._raw(d.partOf)) == 4096)
        for key in random.Random(m).sample(sorted(keys), min(each, len(keys))):
            u = pack.unpack_tile(pack.read_blob(d.tiles[key]), int(d.marks))
            L = lua_adt(lua, m, key)
            lv = np.array([[L.vx[i + 1], L.vh[i + 1] - L.base, L.vz[i + 1]] for i in range(int(L.nv))])
            check("10 map %d ADT %d read in Lua as unpack_tile reads it" % (m, key),
                  np.array_equal(lv, u["verts"]) and int(L.np) == len(u["poly"]) and int(L.nd) == len(u["drops"]))
            # (a slice a pace: every read paces, its cells four times at least, however few its polygons; 50 askings
            # a slice read a small ADT, 113 polygons, in one)
            k, s, fl, n = ground_read(lua, m, key, budget=1)
            check("10 ... its ground read in %d slices" % n, len(k) == 128 * 128 and n > 4)


def main():
    shard_limits()
    M_flat2 = scenes()
    M_reach = reach_cases()
    bytes_cases(M_flat2, M_reach)
    shipped()
    print("%d problems" % len(problems))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
