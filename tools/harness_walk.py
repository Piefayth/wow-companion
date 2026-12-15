"""Synthetic Recast scenes and their real Lua reader."""
import os
import sys
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "nav"))
sys.path.insert(0, HERE)
import bake  # noqa: E402  (imports guard)
import luagame  # noqa: E402
import mesh  # noqa: E402
import pack  # noqa: E402
from geometry import TILE, WATER  # noqa: E402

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
                    Q, K, np.full(len(Q), -1e9), x0, y0, cache_dir=bake.TEST_CACHE)


def joined(scenes, seeds=()):
    """scenes {(tx, ty): (triangles, liquids)} baked and joined."""
    subs = {}
    for (tx, ty), (tris, liq) in scenes.items():
        cx, cy = (32 - ty) * TILE, (32 - tx) * TILE
        subs[tx, ty] = baked(tris, liq, cx - TILE, cy - TILE)
    return mesh.joined(subs, list(seeds), log=lambda *_: None)


def one(tris, liquids=(), seeds=()):
    return joined({(31, 31): (tris, liquids)}, seeds)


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


def game(M, arrow=True):
    """test_arrow's stand-in of the game (harness_arrow) with Travel (its data, Travel.lua, Walk.lua, Plan.lua) over M
    packed as map 1, its data's places none, and the arrow (addon/WowCompanion_Nav/Arrow.lua) unless not asked."""
    import harness_arrow as ar
    tiles, head = pack.pack(M)
    L = luagame.runtime()
    ar.game(L)
    L.execute(luagame.ENCODING)
    root = os.path.join(os.path.dirname(HERE), "addon")
    for f in ("TravelData", "Travel", "Walk", "Plan"):
        L.execute(open(os.path.join(root, "WowCompanion_Travel", f + ".lua"), "rb").read())
    which = np.zeros(4096, np.uint8)
    t = L.table()
    for (tx, ty), s_ in tiles.items():
        which[ty * 64 + tx] = 1
        t[ty * 64 + tx] = s_
    g = L.globals()
    g.WC.Travel.Maps[1] = L.table_from({"reach": head["reach"], "drops": head["drops"], "parts": pack.text(which.tobytes()), "marks": head["marks"], "tiles": t})
    if arrow:
        L.execute(open(ar.ARROW, "rb").read())
    L.execute("""
local T = WC.Travel
T.Game.AddOnExists = function(n) return n == "WowCompanion_Walk1" end
T.Game.LoadAddOn = function() return true end
T.Game.Inflate = function(s) return C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(s), 1) end
T.Data.nodes, T.Data.transports, T.Data.entrances, T.Data.transfers, T.Data.passages = {}, {}, {}, {}, {}
LOAD_TRAVEL = function() end
WC.Problem = error""")
    return L
