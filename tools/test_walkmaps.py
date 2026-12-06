"""Tests for our walking maps' rules (tools/nav/surfaces.py, reach.py) on tiles made here.

    python tools/test_walkmaps.py        (needs numpy, scipy and lupa: the developers' Python, not -I)

Each case builds a tile by hand (flat or sloped terrain, a hole, water, model triangles) and holds:
  1. flat ground: every cell one surface at the ground's height, the whole tile one component, each
     cell stepping to the next along u and along v
  2. the slope limit: ground at 45 degrees is walked, at 55 it is not, and the top of a 55 degree
     bank only drops to its foot (one way) when the bank is no higher than a fall may be
  3. a hole in the terrain is no ground
  4. a wall no sample sees (a vertical sheet) parts the ground; a door in it joins it again, and the
     steps through it are the door's; a wall through the middle of cells makes each two surfaces
  5. a floor over the ground is a second surface, stepping only to the floor, dropping to the ground at its
     edges; a ceiling lower than a body takes the ground under it;
     a floor's underside (a triangle facing down) is no floor
  6. water deeper than a swim is a water surface, shallow water is ground, the sea
     the game tires you in is nothing
  7. a sample's place: a tile's cell (I, J) is the ground at x0 + I cells, y0 + J cells (the corner
     Sources.lua's Ground counts from), with the tile's rows read from the north-west
  8. two tiles side by side are one walk (the samples they share are the same nodes in both); reach
     from a fixed place gets everything joined to it (walked to), and what a drop leads to, over a
     tile's edge too (by a drop only), and nothing behind a wall or up a cliff; the cell steps over an
     edge, a walk along u and along v and a drop, each kept once, by the tile it leaves; a step off the
     maps (a model past an edge where the map has no tile) counted
  every build: its surfaces and cell steps worked out again from its own sample steps (derived), and the
     steps reach.py keeps read back as the format says to the builds' (kept); a cliff and a 60 degree bank
     drop one way, over cells
  9. the packed data addon (tools/nav/pack.py) read back by the Compendium's Sources.lua under Lua 5.1 (needs lupa):
     each cell's kind, spread and floors, whole and in slices; reach from the fixed places and the player's points;
     the cell steps unpacked (unpack_tile) to what was packed
"""
import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "nav"))
import reach  # noqa: E402
import surfaces  # noqa: E402
from geometry import TILE, UNIT  # noqa: E402

problems = []


def check(what, ok):
    if not ok:
        problems.append(what)


class Flat:
    """A tile whose ground is height(x, y) at each terrain vertex, x and y the world's; x0, y0 its least."""

    def __init__(self, height=lambda x, y: 0.0, x0=0.0, y0=0.0):
        self.heights = np.zeros((16, 16, 145), np.float32)
        self.base = np.zeros((16, 16, 3), np.float32)
        self.holes = np.zeros((128, 128), bool)
        self.has = np.ones((16, 16), bool)
        self.liquid_z = np.full((129, 129), np.nan, np.float32)
        self.liquid = np.zeros((128, 128), np.uint8)
        self.triangles = np.zeros((0, 3, 3), np.float32)
        for cy in range(16):
            for cx in range(16):
                for r in range(9):
                    for c in range(9):
                        self.heights[cy, cx, r * 17 + c] = height(x0 + TILE - (cy * 8 + r) * UNIT, y0 + TILE - (cx * 8 + c) * UNIT)
                for r in range(8):
                    for c in range(8):
                        self.heights[cy, cx, r * 17 + 9 + c] = height(x0 + TILE - (cy * 8 + r + 0.5) * UNIT, y0 + TILE - (cx * 8 + c + 0.5) * UNIT)

    def water(self, z, kind=1):
        self.liquid_z[:] = z
        self.liquid[:] = kind
        return self

    def quad(self, a, b, c, d):
        """Two triangles on four world points."""
        t = np.array([[a, b, c], [a, c, d]], np.float32)
        self.triangles = np.concatenate([self.triangles, t])
        return self


def build(tile, x0=0.0, y0=0.0, around=None, seeds=()):
    """around: {(du, dv): the neighbour du tiles north and dv west}. Every build's cell steps are held to its
    sample steps (derived)."""
    tiles = dict(around or {})
    tiles[0, 0] = tile
    grid = {(du, dv): surfaces.quads(tiles[du, dv]) if (du, dv) in tiles else None for du in (-1, 0, 1) for dv in (-1, 0, 1)}
    tris = np.concatenate([n.triangles for n in tiles.values()])
    debug = {}
    out = surfaces.build(surfaces.widen(grid), tris, x0, y0, seeds=seeds, debug=debug)
    derived(out, debug)
    return out


def derived(out, d):
    """The surfaces and cell steps held to the samples' own: a surface is a cell's nodes joined by steps inside
    the cell (each of the tile's nodes on one, a step inside a cell never between two, and as many surfaces as
    the steps inside the cells leave pieces), its numbers its nodes'; a step or drop between two of the tile's
    nodes is one between their surfaces (none within one), one from a node of the tile to a margin node ends
    at that node's sample and height."""
    from scipy.sparse import coo_matrix
    from scipy.sparse.csgraph import connected_components
    E, M, sub = d["S"], surfaces.PAD * surfaces.SUB, surfaces.SUB
    oi, oj = d["ns"] // E - M, d["ns"] % E - M
    S = 128 * sub
    own = (oi >= 0) & (oi < S) & (oj >= 0) & (oj < S)
    sf, n = d["surface"], len(out["cell"])
    cell = np.where(own, oi // sub * 128 + oj // sub, -1)
    wa, wb = d["wa"], d["wb"]
    inside = own[wa] & own[wb] & (cell[wa] == cell[wb])
    pieces = connected_components(coo_matrix((np.ones(int(inside.sum())), (wa[inside], wb[inside])), shape=(len(sf), len(sf))), directed=False)[1]
    o = np.flatnonzero(own)
    check("surfaces: each node of the tile on one, none in the margin", (sf[o] >= 0).all() and (sf[o] < n).all() and (sf[~own] == -1).all())
    check("surfaces: a step inside a cell never joins two, and each is one piece of its cell",
          (sf[wa[inside]] == sf[wb[inside]]).all() and len(np.unique(pieces[o])) == n == len(np.unique(sf[o])))
    nodes = np.bincount(sf[o], minlength=n)
    zsum = np.bincount(sf[o], weights=d["nz"][o], minlength=n)
    by = np.argsort(sf[o], kind="stable")
    starts = np.searchsorted(sf[o][by], np.arange(n))
    lo, hi = (f.reduceat(d["nz"][o][by], starts) if n else np.zeros(0) for f in (np.minimum, np.maximum))
    ground = np.bincount(sf[o], weights=d["kind"][o] == surfaces.GROUND, minlength=n) > 0
    check("surfaces: each one's cell, nodes, heights, kind and component are its nodes'",
          (out["cell"][sf[o]] == cell[o]).all() and (out["comp"][sf[o]] == d["comp"][o]).all() and (out["nodes"] == nodes).all()
          and np.allclose(out["z"], zsum / np.maximum(nodes, 1), atol=1e-3) and np.allclose(out["zmin"], lo, atol=1e-3)
          and np.allclose(out["zmax"], hi, atol=1e-3) and ((out["kind"] == surfaces.GROUND) == ground).all())
    check("surfaces: sorted by cell then height", (np.diff(out["cell"].astype(np.int64) * 100000 + out["z"]) >= 0).all())

    def as_set(a):
        return set(map(tuple, np.round(a, 3).tolist()))

    for what, a, b, inner, over in (("step", wa, wb, "walk_in", "walk_over"), ("drop", d["fa"], d["fb"], "drop_in", "drop_over")):
        a, b = a[own[a]], b[own[a]]
        keep = own[b] & (sf[a] != sf[b])
        want_in = as_set(np.stack([sf[a[keep]], sf[b[keep]]], 1))
        want_over = as_set(np.stack([sf[a[~own[b]]], oi[b[~own[b]]], oj[b[~own[b]]], d["nz"][b[~own[b]]]], 1))
        check("cell steps: each %s between two cells' surfaces is a %s between two of their nodes, and each such %s is one" % (what, what, what),
              as_set(out[inner]) == want_in and len(out[inner]) == len(want_in))
        check("cell steps: each %s over the tile's edge is one from a node of the tile to a margin node" % what,
              as_set(out[over]) == want_over and len(out[over]) == len(want_over))


def read_steps(lv, key):
    """A tile's cell steps (reach.solve's "walks" and "falls") read as the format says, each a
    (kind, (tile, row), (tile, row)): a row is a surface of a tile; way 0 +u, 1 +v, 2 -u, 3 -v; +u is north
    past the tile's edge (ty - 1), +v west (tx - 1)."""
    ways = np.array(((1, 0), (0, 1), (-1, 0), (0, -1)))
    t = lv[key]
    out = []
    for kind, rows in (("walk", t["walks"]), ("fall", t["falls"])):
        rows = rows.astype(np.int64)
        k = 1 if kind == "walk" else rows[:, 2]
        I = t["cell"][rows[:, 0]].astype(np.int64) // 128 + ways[rows[:, 1], 0] * k
        J = t["cell"][rows[:, 0]].astype(np.int64) % 128 + ways[rows[:, 1], 1] * k
        tx, ty = key[0] - J // 128, key[1] - I // 128
        cell = (I % 128) * 128 + J % 128
        to = np.zeros(len(rows), np.int64)
        for there in set(zip(tx.tolist(), ty.tolist())):
            sel = (tx == there[0]) & (ty == there[1])
            first, end = (np.searchsorted(lv[there]["cell"], cell[sel] + d) for d in (0, 1))
            to[sel] = first + rows[sel, -1]
            check("cell steps: an ordinal within its cell", (to[sel] < end).all())
        out += [(kind, (key, a), ((x, y), b)) for a, x, y, b in zip(rows[:, 0].tolist(), tx.tolist(), ty.tolist(), to.tolist())]
    return out


def surfaces_at(out, I, J):
    a, b = np.searchsorted(out["cell"], [I * 128 + J, I * 128 + J + 1])
    return [(float(out["z"][k]), int(out["kind"][k])) for k in range(a, b)]


def comps_at(out, I, J):
    a, b = np.searchsorted(out["cell"], [I * 128 + J, I * 128 + J + 1])
    return {int(c) for c in out["comp"][a:b]}


def kept(lv, built):
    """reach.solve's cell steps read back are the builds' own: within a tile between the same surfaces, over an
    edge to the neighbour's surface of its node at the margin node's sample and height."""
    S = 128 * surfaces.SUB
    nodes = {}
    for key, b in built.items():
        for i, j, z, _, s_ in b["band"].tolist():
            nodes.setdefault((key, int(i), int(j)), []).append((z, int(s_)))
    for key, b in built.items():
        st = read_steps(lv, key)
        for kind, inner, over in (("walk", "walk_in", "walk_over"), ("fall", "drop_in", "drop_over")):
            got = {(a[1], c[1]) for k, a, c in st if k == kind and c[0] == key}
            check("cell steps: each %s kept in a tile is the build's" % kind, got == {(int(x), int(y)) for x, y in b[inner]})
            got = {(a[1], c[0], c[1]) for k, a, c in st if k == kind and c[0] != key}
            want = set()
            for a, i, j, z in b[over].tolist():
                there = (key[0] - int(j // S), key[1] - int(i // S))
                held = [s_ for z_, s_ in nodes.get((there, int(i % S), int(j % S)), ()) if abs(z_ - z) < 0.02]
                check("cell steps: a margin node is one node of its tile's band", len(held) == 1)
                want |= {(int(a), there, h) for h in held}
            check("cell steps: each %s over an edge kept is the build's" % kind, got == want)


def steps_of(out):
    """A tile alone, solved: its surfaces and its cell steps as read_steps reads them."""
    lv = reach.solve({(5, 5): out})[0]
    kept(lv, {(5, 5): out})
    return lv[5, 5], read_steps(lv, (5, 5))


def packed():
    """9: what pack.py writes, Travel's Walk.lua loads and the Compendium's Sources.lua reads under Lua 5.1: random tiles' surfaces
    come back as Ground's cells (kind, spread, floors), whole and in slices; reach is the fixed places'
    components and, from the player's points, the floor each stands on and what its drops lead to."""
    import base64
    import random
    import zlib
    try:
        from lupa import lua51
    except ImportError:
        import game  # noqa: F401  (puts this PC's packages on the path)
        from lupa import lua51
    import pack
    rnd = random.Random(7)
    # components 0..5: 0 holds a fixed place, 1 is dropped to from 0, 2 from 1; 3 and 4 nothing reaches, 3 drops to 4
    whole = {"reach": np.array([2, 1, 1, 0, 0, 0], np.uint8), "drops": np.array([[0, 1], [1, 2], [3, 4]], np.int32)}
    lv = {}
    for key in ((3, 7), (4, 7)):
        cells, zs, kinds, comps = [], [], [], []
        for cell in range(16384):
            z = rnd.uniform(-500, 2000)
            for _ in range(rnd.choice((0, 1, 1, 1, 2, 3))):
                cells.append(cell)
                zs.append(round(z * 4) / 4)
                kinds.append(rnd.choice((1, 1, 2)))
                comps.append(rnd.randrange(6))
                z += rnd.choice((0.5, 3, 40))
        comps = np.array(comps, np.int32)
        n = len(cells)
        walks = np.unique([(rnd.randrange(n), rnd.randrange(2), rnd.choice((0, 0, 0, 1, 2))) for _ in range(n)], axis=0)
        falls = np.unique([(rnd.randrange(n), rnd.randrange(4), rnd.randrange(6), rnd.choice((0, 0, 1))) for _ in range(n // 20)], axis=0)
        lv[key] = {"cell": np.array(cells, np.uint16), "z": np.array(zs, np.float32), "kind": np.array(kinds, np.uint8),
                   "comp": comps, "reach": whole["reach"][comps], "walks": walks, "falls": falls}
    tiles, head = pack.pack(lv, whole)
    for key, s in tiles.items():
        cell, z, kind, comp, walks, falls = pack.unpack_tile(zlib.decompress(base64.b64decode(s)))
        t = lv[key]
        check("pack: a tile unpacks to what went in", (cell == t["cell"]).all() and (z == t["z"]).all() and (kind == t["kind"]).all() and (comp == t["comp"]).all())
        check("pack: a tile's cell steps unpack to what went in",
              (np.unique(walks, axis=0) == t["walks"]).all() and (np.unique(falls, axis=0) == t["falls"]).all() and len(walks) == len(t["walks"]) and len(falls) == len(t["falls"]))
    lua = lua51.LuaRuntime(encoding="latin-1", unpack_returned_tuples=True)
    wrap = lua.eval("function(f) return function(...) return f(...) end end")
    inflate = wrap(lambda s: zlib.decompress(base64.b64decode(s)).decode("latin-1"))
    lua.execute("InCombatLockdown = function() return false end local t = 0 debugprofilestop = function() t = t + 0.01 return t end")
    addons = pack.sources(9, tiles, head)
    root = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "addon")
    loads = []
    game = lua.table(Inflate=inflate, AddOnExists=wrap(lambda name: name in addons or name == "WowCompanion_Travel"), Fight=wrap(lambda: False))

    def load(name):
        loads.append(name)
        if name == "WowCompanion_Travel":
            lua.execute("WC = WC or {} WC.Travel = {}")
            lua.execute(open(os.path.join(root, "WowCompanion_Travel", "Walk.lua"), encoding="utf-8").read())
            lua.globals().WC.Travel.Game = game
            return True
        for f, body in addons.get(name, ())[1:]:
            lua.execute(body)
        return name in addons
    game.LoadAddOn = wrap(load)
    lua.globals().HarvestChecklist = lua.table(Game=game)
    S = lua.execute(open(os.path.join(root, "Harvest_Checklist", "Sources.lua"), encoding="utf-8").read() + "\nreturn HarvestChecklist.Sources")
    main = addons["WowCompanion_Walk9"][0][1]
    check("pack: the map's addon and its parts load on demand and need Travel",
          "## LoadOnDemand: 1" in main and "## Dependencies: WowCompanion, WowCompanion_Travel\n" in main and len(addons) >= 2
          and all("## Dependencies: WowCompanion, WowCompanion_Travel\n" in files[0][1] for name, files in addons.items()))
    lost = lua51.LuaRuntime(encoding="latin-1", unpack_returned_tuples=True)
    lost.execute("InCombatLockdown = function() return false end HarvestChecklist = { Game = { AddOnExists = function() return true end, "
                 "LoadAddOn = function() TRIED = (TRIED or 0) + 1 return false end } }")
    S2 = lost.execute(open(os.path.join(root, "Harvest_Checklist", "Sources.lua"), encoding="utf-8").read() + "\nreturn HarvestChecklist.Sources")
    first = S2.Ground(9, 0, 0)
    check("Sources: a Travel that will not load is no walking maps after one try",
          first is True and S2.Ground(9, 0, 0) is None and not S2.HasGround(9) and lost.globals().TRIED == 1)
    check("Sources: maps while Travel waits to be loaded", S.HasGround(9) and S.Ground(9, 0, 0) is True and loads == ["WowCompanion_Travel"])
    check("Sources: maps where they are installed, none elsewhere", S.HasGround(9) and not S.HasGround(8) and S.Ground(8, 0, 0) is None)
    x0, y0 = (31 - 7) * TILE, (31 - 3) * TILE
    mine = lv[3, 7]
    n = len(mine["cell"])
    while S.Ground(9, x0 + 1, y0 + 1) is True:
        pass
    check("Sources: the map's addon and one part loaded, one at a time", loads == ["WowCompanion_Travel", "WowCompanion_Walk9", "WowCompanion_Walk9_1"])
    check("Sources: no tile where none was packed", S.Ground(9, x0 - 1, y0 + 1) is False)

    def at(cell):
        return x0 + (cell // 128 + 0.5) * TILE / 128, y0 + (cell % 128 + 0.5) * TILE / 128

    def floors_of(cell):
        a, b = np.searchsorted(mine["cell"], [cell, cell + 1])
        out = []
        for k in range(a, b):
            if out and mine["z"][k] - mine["z"][k - 1] <= 2:
                out[-1].append(k)
            else:
                out.append([k])
        return out

    # a cell of one floor, all of component 3; one of two floors, its top floor all 5; one of two floors both 5
    one = next(c for c in range(16384) if len(floors_of(c)) == 1 and all(mine["comp"][k] == 3 for k in floors_of(c)[0]))
    two = next(c for c in range(16384) if len(floors_of(c)) == 2 and all(mine["comp"][k] == 5 for k in floors_of(c)[1])
               and all(mine["comp"][k] != 5 for k in floors_of(c)[0]))
    top = float(mine["z"][floors_of(two)[1][0]])

    def point(cell, z=None, ze=None):
        x, y = at(cell)
        return lua.table(x=x, y=y, z=z, ze=ze)

    cases = (([], {0, 1, 2}), ([point(one)], {0, 1, 2, 3, 4}), ([point(two)], {0, 1, 2}),
             ([point(two, top + 0.3, 0.5)], {0, 1, 2, 5}), ([point(two, top + 3, 0.5)], {0, 1, 2}))
    for given, want in cases:
        R = S.Reach(9, lua.table_from(given))
        steps = 0
        while R.Step(0.001) is False:
            steps += 1
        what = "%d points" % len(given) + ("" if not given else " (z %s)" % given[0].z)
        check("Sources: reach from %s is %s" % (what, sorted(want)), {c for c in range(6) if R.got[c] or (c in (0, 1, 2))} == want)
        whole_ = S.Ground(9, x0 + 1, y0 + 1, R)
        sliced, calls = True, 0
        R2 = S.Reach(9, lua.table_from(given))
        while R2.Step(None) is False:
            pass
        while sliced is True:
            sliced = S.Ground(9, x0 + 1, y0 + 1, R2, 0.001)
            calls += 1
        def flat(fl):
            return {int(k): list(v.values()) for k, v in fl.items()}
        check("Sources: Ground in slices is Ground whole", calls > 2 and sliced[:6] == whole_[:6] and flat(sliced[6]) == flat(whole_[6]))
        s, gx0, gy0, cs, C, spread, floors = S.Ground(9, x0 + 1, y0 + 1, R)
        check("Sources: a tile's corner, cell and count", (gx0, gy0, C) == (x0, y0, 128) and abs(cs - TILE / 128) < 1e-9)
        s, spread = s.encode("latin-1"), spread.encode("latin-1")
        ok = len(s) == 16384
        k = 0
        for cell in range(16384):
            rows = []
            while k < n and mine["cell"][k] == cell:
                rows.append((float(mine["z"][k]), int(mine["kind"][k]), int(mine["comp"][k]) in want))
                k += 1
            kept = [r for r in rows if r[2]]
            v = 1 if any(kk == 1 for _, kk, _ in kept) else 2 if kept else 3 if rows else 0
            heights = []
            for z, _, _ in kept:
                if not heights or z - last > 2:
                    heights.append(z)
                last = z
            sp = min(255, int(kept[-1][0] - kept[0][0])) if kept else 0
            fl = floors[cell + 1]
            got = [fl[i] for i in range(1, len(fl) + 1)] if fl else None
            if s[cell] != v or spread[cell] != sp or (got or None) != (heights if len(heights) > 1 else None):
                ok = False
                break
        check("Sources: Ground with reach from %s says each cell's kind, spread and floors" % what, ok)


def main():
    # 1
    out = build(Flat(lambda x, y: 7.0))
    check("flat: a surface in every cell", len(out["cell"]) == 128 * 128 and (out["z"] == 7.0).all())
    check("flat: one component", int(out["comps"][0]) == 1 and len(out["drops"]) == 0)
    t, st = steps_of(out)
    check("flat: each cell steps to the next along u and along v, nothing else",
          len(st) == 2 * 128 * 127 and all(k == "walk" and int(t["cell"][b[1]]) - int(t["cell"][a[1]]) in (1, 128) for k, a, b in st))

    # 2: a bank along x between x = 200 and 200 + run, rising rise
    for degrees, walked in ((45, True), (55, False)):
        rise = 8.0
        run = rise / math.tan(math.radians(degrees))
        out = build(Flat(lambda x, y: min(max((x - 200) / run, 0.0), 1.0) * rise))
        low, high = comps_at(out, 10, 60), comps_at(out, 100, 60)
        check("%d degrees: the two sides %s" % (degrees, "one walk" if walked else "apart"), (low == high) == walked)
        if not walked:
            drops = {(int(a), int(b)) for a, b in out["drops"]}
            reach_down = any((h, l) in drops for h in high for l in low)
            # the bank is under the samples' spacing nowhere: its top drops to its foot only through its own cells
            check("55 degrees: no drop up", not any((l, h) in drops for h in high for l in low))
            check("55 degrees: nothing on the bank itself", not surfaces_at(out, int((200 + run / 2) / UNIT), 60) or run < UNIT)
            check("55 degrees: its top drops to its foot", reach_down)
    # a cliff: 6 yards straight down drops one way
    out = build(Flat(lambda x, y: 6.0 if x > 200.01 else 0.0))
    low, high = comps_at(out, 10, 60), comps_at(out, 100, 60)
    drops = {(int(a), int(b)) for a, b in out["drops"]}
    check("cliff: apart, a drop down, none up", low != high and any((h, l) in drops for h in high for l in low) and not any((l, h) in drops for h in high for l in low))
    t, st = steps_of(out)
    falls = [(a, b) for k, a, b in st if k == "fall"]
    check("cliff: in each column a drop down it, along -u, to the foot; no step joins top and foot",
          {int(t["cell"][a[1]]) % 128 for a, b in falls} == set(range(128))
          and all(t["z"][a[1]] > 5 and t["z"][b[1]] < 1 and t["cell"][b[1]] < t["cell"][a[1]] for a, b in falls)
          and all(abs(float(t["z"][a[1]]) - float(t["z"][b[1]])) < 2 for k, a, b in st if k == "walk"))
    # a 60 degree bank 12 yards high: its top drops over it, two cells and more
    run = 12.0 / math.tan(math.radians(60))
    t, st = steps_of(build(Flat(lambda x, y: min(max((x - 200) / run, 0.0), 1.0) * 12.0)))
    cells_ = lambda a, b: (int(t["cell"][a[1]]) - int(t["cell"][b[1]])) // 128
    falls = [(a, b) for k, a, b in st if k == "fall"]
    check("a 60 degree bank: drops from its top over it to its foot, along -u, two cells and more",
          falls and all(t["z"][a[1]] > 11 and t["z"][b[1]] < 1 for a, b in falls) and max(cells_(a, b) for a, b in falls) >= 2
          and {int(t["cell"][a[1]]) % 128 for a, b in falls} == set(range(128)))
    out = build(Flat(lambda x, y: 30.0 if x > 200.01 else 0.0))
    check("a 30 yard cliff: no drop", len(out["drops"]) == 0)

    # 3 and 7: a hole at the tile's row 3 from the north, column 5 from the west (greatest y)
    t = Flat()
    t.holes[3, 5] = True
    out = build(t)
    check("hole: no ground there, ground beside", surfaces_at(out, 127 - 3, 127 - 5) == [] and len(surfaces_at(out, 127 - 3, 127 - 6)) == 1)
    out = build(Flat(lambda x, y: x * 0.01 + y * 0.0001))
    z = surfaces_at(out, 40, 90)[0][0]
    check("a cell's place: (I, J) is x0 + I cells, y0 + J cells", abs(z - ((40.5 * UNIT) * 0.01 + (90.5 * UNIT) * 0.0001)) < 0.01)

    # 4: a sheet at x = 300.3 from y = 0 to the tile's far side, 5 yards high
    wall = Flat().quad((300.3, -5, 0), (300.3, TILE + 5, 0), (300.3, TILE + 5, 5), (300.3, -5, 5))
    out = build(wall)
    check("wall: the ground parted", comps_at(out, 10, 60) != comps_at(out, 100, 60) and len(surfaces_at(out, 72, 60)) == 1)

    def across(out):
        """the columns J where a step joins the wall's two sides, the cells I = 71 and 72"""
        t, st = steps_of(out)
        pairs = [(int(t["cell"][a[1]]), int(t["cell"][b[1]])) for k, a, b in st]
        check("cell steps: a step joins one component", all(t["comp"][a[1]] == t["comp"][b[1]] for k, a, b in st))
        return {ca % 128 for ca, cb in pairs if {ca // 128, cb // 128} == {71, 72}}
    check("wall: no step through it", across(out) == set())
    door = Flat().quad((300.3, -5, 0), (300.3, 250, 0), (300.3, 250, 5), (300.3, -5, 5)).quad((300.3, 253, 0), (300.3, TILE + 5, 0), (300.3, TILE + 5, 5), (300.3, 253, 5))
    out = build(door)
    check("door: one walk through 3 yards", comps_at(out, 10, 60) == comps_at(out, 100, 60))
    check("door: the steps through the wall are the door's cell's", across(out) == {60})
    # the same wall and door through the middle of the cells I = 72, between their samples: each such cell
    # two surfaces, and none of them a way through the wall but the door's
    door = Flat().quad((302.1, -5, 0), (302.1, 250, 0), (302.1, 250, 5), (302.1, -5, 5)).quad((302.1, 253, 0), (302.1, TILE + 5, 0), (302.1, TILE + 5, 5), (302.1, 253, 5))
    out = build(door)
    t, st = steps_of(out)
    cellof = lambda e: int(t["cell"][e[1]])
    into = {b[1] for k, a, b in st if cellof(a) // 128 == 71 and cellof(b) // 128 == 72}
    onto = {a[1] for k, a, b in st if cellof(a) // 128 == 72 and cellof(b) // 128 == 73}
    check("a wall through cells: two surfaces of one component in each, one floor", len(surfaces_at(out, 72, 10)) == 2 and len(comps_at(out, 72, 10)) == 1)
    check("a wall through cells: no surface of theirs is a way through but the door's", {int(t["cell"][s_]) % 128 for s_ in into & onto} == {60})
    low = Flat().quad((300.3, -5, 0), (300.3, TILE + 5, 0), (300.3, TILE + 5, 0.4), (300.3, -5, 0.4))
    check("a kerb is stepped over", int(build(low)["comps"][0]) == 1)

    # 5
    bridge = Flat().quad((100, 100, 10), (140, 100, 10), (140, 140, 10), (100, 140, 10))
    out = build(bridge)
    got = surfaces_at(out, int(120 / UNIT), int(120 / UNIT))
    check("a floor over the ground: two surfaces at 0 and 10", [round(z) for z, _ in got] == [0, 10])
    t, st = steps_of(out)
    zs = lambda e: float(t["z"][e[1]])
    walks = [(zs(a), zs(b)) for k, a, b in st if k == "walk"]
    falls = [(zs(a), zs(b)) for k, a, b in st if k == "fall"]
    check("a floor over the ground: the floor steps to the floor, the ground to the ground",
          all(abs(a - b) < 1 for a, b in walks) and sum(a > 5 for a, b in walks) >= 2 * 9 * 8)
    check("a floor over the ground: its edges drop to the ground, and nothing back",
          falls and all(round(a) == 10 and round(b) == 0 for a, b in falls))
    ceiling = Flat().quad((100, 100, 1.2), (140, 100, 1.2), (140, 140, 1.2), (100, 140, 1.2))
    got = surfaces_at(build(ceiling), int(120 / UNIT), int(120 / UNIT))
    check("a low ceiling: only its top", [round(z, 1) for z, _ in got] == [1.2])
    # a slab 4 yards thick: its top faces up, its underside down (wound the other way), as a building's are
    slab = bridge.quad((100, 100, 6), (100, 140, 6), (140, 140, 6), (140, 100, 6))
    got = surfaces_at(build(slab), int(120 / UNIT), int(120 / UNIT))
    check("a slab's underside is no floor: surfaces at 0 and 10 only", [round(z) for z, _ in got] == [0, 10])

    # 6
    got = surfaces_at(build(Flat(lambda x, y: -10.0).water(0.0)), 50, 50)
    check("deep water: a water surface", got == [(0.0, surfaces.WATER)])
    got = surfaces_at(build(Flat(lambda x, y: -0.5).water(0.0)), 50, 50)
    check("shallow water: the ground", got == [(-0.5, surfaces.GROUND)])
    got = surfaces_at(build(Flat(lambda x, y: -10.0).water(0.0, 2)), 50, 50)
    check("the tiring sea: nothing", got == [])

    # 8: tile A (tx 5, ty 5), its neighbour to the north (ty 4) with a wall, and one to the west (tx 4) up a cliff
    w = TILE + 100.2
    for cliff, down in ((20.0, False), (12.0, True)):
        ground = lambda x, y: cliff if y > TILE + 0.01 else 0.0
        A, West = Flat(ground), Flat(ground, 0.0, TILE)
        North = Flat(ground, TILE, 0.0).quad((w, -5, 0), (w, TILE + 5, 0), (w, TILE + 5, 5), (w, -5, 5))
        a = build(A, around={(1, 0): North, (0, 1): West}, seeds=() if down else [(50.0, 50.0, 0.0)])
        north = build(North, TILE, 0.0, around={(-1, 0): A})
        west = build(West, 0.0, TILE, around={(0, -1): A}, seeds=[(50.0, TILE + 50.0, cliff)] if down else ())
        out, whole, counts = reach.solve({(5, 5): a, (5, 4): north, (4, 5): west})
        check("every margin node is its neighbour's own", counts["margin nodes"] == counts["of them the neighbour's own"] > 0)
        check("no step off the maps where every neighbour with ground is there", counts["steps off the maps"] == 0)
        kept(out, {(5, 5): a, (5, 4): north, (4, 5): west})
        st = [e for key in out for e in read_steps(out, key)]
        tiles_ = lambda kind, a, b: [(e[1][0], e[2][0]) for e in st if e[0] == kind].count((a, b))
        I = lambda e: int(out[e[0]]["cell"][e[1]]) // 128
        J = lambda e: int(out[e[0]]["cell"][e[1]]) % 128
        north_steps = [(a, b) for k, a, b in st if k == "walk" and a[0] != b[0] and (5, 4) in (a[0], b[0])]
        check("two tiles: each column steps north over the edge, kept once, by the tile south of it, to the same column",
              len(north_steps) == 128 and all(a[0] == (5, 5) and I(a) == 127 and I(b) == 0 and J(a) == J(b) for a, b in north_steps))
        check("two tiles: no step up the %d yard cliff to the west" % cliff, tiles_("walk", (5, 5), (4, 5)) + tiles_("walk", (4, 5), (5, 5)) == 0)
        west_falls = [(a, b) for k, a, b in st if k == "fall" and a[0] != b[0]]
        if down:
            check("two tiles: the cliff to the west drops in every row over the edge, kept by the tile it leaves",
                  {I(a) for a, b in west_falls} == set(range(128)) and all(a[0] == (4, 5) and b[0] == (5, 5) and J(a) == 0 and J(b) >= 124 for a, b in west_falls))
        else:
            check("two tiles: no drop from a 20 yard cliff", not west_falls)
        here, n, up = out[5, 5]["reach"], out[5, 4], out[4, 5]["reach"]
        cells = n["cell"].astype(int)
        if down:
            check("reach: the cliff's top walked to, its foot only by the drop, 12 yards over a tile's edge",
                  (up == reach.WALK).all() and (here == reach.DROP).all() and len(whole["drops"]) == 1)
            check("reach: the neighbour up to its wall, nothing behind", (n["reach"][cells // 128 < 23] == reach.DROP).all() and not n["reach"][cells // 128 > 24].any())
        else:
            check("reach: the seed's tile whole", (here == reach.WALK).all())
            check("reach: the neighbour up to its wall, nothing behind", (n["reach"][cells // 128 < 23] == reach.WALK).all() and not n["reach"][cells // 128 > 24].any())
            check("reach: not up a 20 yard cliff", not up.any())
    # A at 12 yards and the tile west of it the same, the tile north of it 12 lower: a walk over the v edge, a
    # drop over the u edge; and a tile alone whose own model reaches past its edge, where the map has no tile
    high = lambda x, y: 12.0 if x < TILE - 0.01 else 0.0
    # and a deck at 12 yards from A out over the north tile's ground: a second surface there, stepped onto
    A, West = Flat(high), Flat(high, 0.0, TILE)
    North = Flat(high, TILE, 0.0).quad((TILE - 10, 100, 12), (TILE + 20, 100, 12), (TILE + 20, 120, 12), (TILE - 10, 120, 12))
    built = {(5, 5): build(A, around={(1, 0): North, (0, 1): West}), (4, 5): build(West, 0.0, TILE, around={(0, -1): A}),
             (5, 4): build(North, TILE, 0.0, around={(-1, 0): A})}
    out, whole, counts = reach.solve(built)
    kept(out, built)
    st = [e for key in out for e in read_steps(out, key)]
    I = lambda e: int(out[e[0]]["cell"][e[1]]) // 128
    J = lambda e: int(out[e[0]]["cell"][e[1]]) % 128
    west = [(a, b) for k, a, b in st if k == "walk" and {a[0], b[0]} == {(5, 5), (4, 5)}]
    # (the row I = 127 is the bank down to the north tile)
    check("two tiles: each row steps west over the edge, kept by the tile east of it, to the same row",
          sorted(I(a) for a, b in west)[:127] == list(range(127)) and all(a[0] == (5, 5) and J(a) == 127 and J(b) == 0 and I(a) == I(b) for a, b in west))
    north = [(k, a, b) for k, a, b in st if {a[0], b[0]} == {(5, 5), (5, 4)}]
    deck = {J(a) for k, a, b in north if k == "walk"}
    check("two tiles: each column drops north over the edge but the deck's, which step onto it, kept by the tile they leave",
          {J(a) for k, a, b in north} == set(range(128)) and deck and deck <= set(range(23, 30))
          and all(a[0] == (5, 5) and b[0] == (5, 4) and (k == "fall" and I(b) <= 3 or k == "walk" and I(b) == 0 and out[b[0]]["z"][b[1]] > 11)
                  for k, a, b in north))
    # a floor over ground walled in under it, each of its own component, the floor's found first
    box = Flat().quad((100, 100, 10), (140, 100, 10), (140, 140, 10), (100, 140, 10))
    for (x0_, y0_), (x1_, y1_) in (((100.7, 100.7), (139.3, 100.7)), ((139.3, 100.7), (139.3, 139.3)), ((139.3, 139.3), (100.7, 139.3)), ((100.7, 139.3), (100.7, 100.7))):
        box.quad((x0_, y0_, -1), (x1_, y1_, -1), (x1_, y1_, 5), (x0_, y0_, 5))
    out = build(box)
    got = surfaces_at(out, int(120 / UNIT), int(120 / UNIT))
    check("a floor over walled-in ground: two surfaces, the floor of a component before the ground's, sorted by height",
          [round(z) for z, _ in got] == [0, 10] and len(comps_at(out, int(120 / UNIT), int(120 / UNIT))) == 2)
    # four tiles about a corner, each its own ground (their shared lines differ), water in one, and a chunk of the
    # north tile missing beside A: each build of the samples it shares with another the same, both ways round
    def around(tiles, key):
        x0, y0 = tiles[key][1:]
        return {(round((x - x0) / TILE), round((y - y0) / TILE)): t for k, (t, x, y) in tiles.items() if k != key}
    tiles = {(5, 5): (Flat(lambda x, y: 2.0), 0.0, 0.0), (5, 4): (Flat(lambda x, y: 2.3, TILE, 0.0), TILE, 0.0),
             (4, 5): (Flat(lambda x, y: -0.6, 0.0, TILE).water(3.0), 0.0, TILE), (4, 4): (Flat(lambda x, y: 2.9, TILE, TILE), TILE, TILE)}
    north = tiles[5, 4][0]
    north.has[15, 8] = False   # its row nearest A, the chunk at v 56..63: no heights, as the reader leaves one
    north.heights[15, 8] = 0.0
    built = {key: build(t, x0, y0, around=around(tiles, key)) for key, (t, x0, y0) in tiles.items()}
    try:
        out, whole, counts = reach.solve(built)
        kept(out, built)
        same = counts["margin nodes"] == counts["of them the neighbour's own"] > 0
    except ValueError:
        same = False
    S = 128 * surfaces.SUB
    M = surfaces.PAD * surfaces.SUB
    for (ytx, yty), y in built.items():
        for (xtx, xty), x in built.items():
            du, dv = yty - xty, ytx - xtx
            if (du, dv) == (0, 0):
                continue
            m = y["margin"]
            mine = int(((np.floor_divide(m[:, 0], S) == du) & (np.floor_divide(m[:, 1], S) == dv)).sum())
            span = lambda d, a: (a >= 0) & (a < M) if d == 1 else (a >= S - M) & (a < S) if d == -1 else (a >= 0) & (a < S)
            b = x["band"]
            theirs = int((span(du, b[:, 0]) & span(dv, b[:, 1])).sum())
            same &= mine == theirs
    check("four tiles about a corner, their ground, water and a missing chunk differing: each one's margin is its "
          "neighbours' own nodes there, all of them", same)
    a = built[5, 5]
    edge = (a["cell"] // 128 == 127) & (a["cell"] % 128 >= 57) & (a["cell"] % 128 <= 62)
    check("a missing chunk beside a tile gives its edge no heights", edge.any() and np.allclose(a["z"][edge], 2.0, atol=1e-3))
    # a node is matched to its sample's node within SAME of its height, wherever the sample is in the tile
    band_ = {"band": np.array([[511, 3, 1000.0, 0, 0], [511, 3, 1000.5, 0, 1], [0, 0, -500.0, 0, 2], [7, 9, 10.0, 0, 3]])}
    got = reach.match(reach.band(band_), [511, 511, 511, 511, 0, 7, 9], [3, 3, 3, 4, 0, 9, 7],
                      np.array([1000.015, 1000.03, 1000.49, 1000.0, -500.0, 10.0, 10.0]))
    check("match: within SAME of a node of the same sample, not past it, nor another sample's",
          [int(r) for r in got] == [0, -1, 1, -1, 2, 3, -1])
    pier = Flat().quad((TILE - 10, 100, 3), (TILE + 20, 100, 3), (TILE + 20, 110, 3), (TILE - 10, 110, 3))
    out, whole, counts = reach.solve({(5, 5): build(pier)})
    check("a model past the tile's edge where the map has no tile: its steps off the maps counted",
          counts["steps off the maps"] > 0 and not any(b[0] != (5, 5) for k, a, b in read_steps(out, (5, 5))))

    packed()
    for p in problems:
        print("FAILED: " + p)
    print("walking maps: %s" % ("ok" if not problems else "%d problems" % len(problems)))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
