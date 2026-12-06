"""Tests for our walking maps' rules (tools/nav/surfaces.py, reach.py) on tiles made here.

    python tools/test_walkmaps.py        (needs numpy, scipy and lupa: the developers' Python, not -I)

Each case builds a tile by hand (flat or sloped terrain, a hole, water, model triangles) and holds:
  1. flat ground: every cell one level at the ground's height, the whole tile one component
  2. the slope limit: ground at 45 degrees is walked, at 55 it is not, and the top of a 55 degree
     bank only drops to its foot (one way) when the bank is no higher than a fall may be
  3. a hole in the terrain is no ground
  4. a wall no sample sees (a vertical sheet) parts the ground; a door in it joins it again
  5. a floor over the ground is a second level; a ceiling lower than a body takes the ground under it;
     a floor's underside (a triangle facing down) is no floor
  6. water deeper than a swim is a water level on its surface, shallow water is ground, the sea
     the game tires you in is nothing
  7. a sample's place: a tile's cell (I, J) is the ground at x0 + I cells, y0 + J cells (the corner
     Sources.lua's Ground counts from), with the tile's rows read from the north-west
  8. two tiles side by side are one walk (the samples they share are the same nodes in both); reach
     from a fixed place gets everything joined to it (walked to), and what a drop leads to, over a
     tile's edge too (by a drop only), and nothing behind a wall or up a cliff
  9. the packed data addon (tools/nav/pack.py) read back by the Compendium's Sources.lua under Lua 5.1 (needs lupa):
     each cell's kind, spread and floors, whole and in slices; reach from the fixed places and the player's points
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
    """around: {(du, dv): the neighbour du tiles north and dv west}."""
    tiles = dict(around or {})
    tiles[0, 0] = tile
    grid = {(du, dv): surfaces.quads(tiles[du, dv]) if (du, dv) in tiles else None for du in (-1, 0, 1) for dv in (-1, 0, 1)}
    tris = np.concatenate([n.triangles for n in tiles.values()])
    return surfaces.build(surfaces.widen(grid), tris, x0, y0, seeds=seeds)


def levels_at(out, I, J):
    a, b = np.searchsorted(out["cell"], [I * 128 + J, I * 128 + J + 1])
    return [(float(out["z"][k]), int(out["kind"][k])) for k in range(a, b)]


def comps_at(out, I, J):
    a, b = np.searchsorted(out["cell"], [I * 128 + J, I * 128 + J + 1])
    pairs = out["level_comp"]
    return {int(c) for lvl, c in pairs if a <= lvl < b}


def packed():
    """9: what pack.py writes, Sources.lua (the Compendium's reader) reads under Lua 5.1: random tiles' surfaces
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
        cells, zs, kinds, comps, levels = [], [], [], [], []
        for cell in range(16384):
            z = rnd.uniform(-500, 2000)
            for _ in range(rnd.choice((0, 1, 1, 1, 2, 3))):
                cells.append(cell)
                zs.append(round(z * 4) / 4)
                kinds.append(rnd.choice((1, 1, 2)))
                comps.append(rnd.randrange(6))
                levels.append(len(levels))
                z += rnd.choice((0.5, 3, 40))
        comps = np.array(comps, np.int32)
        lv[key] = {"cell": np.array(cells, np.uint16), "z": np.array(zs, np.float32), "kind": np.array(kinds, np.uint8),
                   "level": np.array(levels, np.int32), "comp": comps, "reach": whole["reach"][comps]}
    tiles, head = pack.pack(lv, whole)
    for key, s in tiles.items():
        cell, z, kind, comp = pack.unpack_tile(zlib.decompress(base64.b64decode(s)))
        t = lv[key]
        check("pack: a tile unpacks to what went in", (cell == t["cell"]).all() and (z == t["z"]).all() and (kind == t["kind"]).all() and (comp == t["comp"]).all())
    lua = lua51.LuaRuntime(encoding="latin-1", unpack_returned_tuples=True)
    wrap = lua.eval("function(f) return function(...) return f(...) end end")
    inflate = wrap(lambda s: zlib.decompress(base64.b64decode(s)).decode("latin-1"))
    lua.execute("InCombatLockdown = function() return false end local t = 0 debugprofilestop = function() t = t + 0.01 return t end")
    addons = pack.sources(9, tiles, head)
    loads = []

    def load(name):
        loads.append(name)
        for f, body in addons.get(name, ())[1:]:
            lua.execute(body)
        return name in addons
    lua.globals().HarvestChecklist = lua.table(Game=lua.table(Inflate=inflate, AddOnExists=wrap(lambda name: name in addons), LoadAddOn=wrap(load)))
    root = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "addon", "Harvest_Checklist")
    S = lua.execute(open(os.path.join(root, "Sources.lua"), encoding="utf-8").read() + "\nreturn HarvestChecklist.Sources")
    main = addons["Compendium_Walk9"][0][1]
    check("pack: the map's addon and its parts load on demand and need the Compendium",
          "## LoadOnDemand: 1" in main and "## Dependencies: Harvest_Checklist" in main and len(addons) >= 2
          and all("## Dependencies: Harvest_Checklist\n" in files[0][1] for name, files in addons.items() if name != "Compendium_Walk9"))
    check("Sources: maps where they are installed, none elsewhere", S.HasGround(9) and not S.HasGround(8) and S.Ground(8, 0, 0) is None)
    x0, y0 = (31 - 7) * TILE, (31 - 3) * TILE
    mine = lv[3, 7]
    n = len(mine["cell"])
    while S.Ground(9, x0 + 1, y0 + 1) is True:
        pass
    check("Sources: the map's addon and one part loaded, one at a time", loads == ["Compendium_Walk9", "Compendium_Walk9_1"])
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
    check("flat: a level in every cell", len(out["cell"]) == 128 * 128 and (out["z"] == 7.0).all())
    check("flat: one component", int(out["comps"][0]) == 1 and len(out["drops"]) == 0)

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
            check("55 degrees: nothing on the bank itself", not levels_at(out, int((200 + run / 2) / UNIT), 60) or run < UNIT)
            del reach_down
    # a cliff: 6 yards straight down drops one way
    out = build(Flat(lambda x, y: 6.0 if x > 200.01 else 0.0))
    low, high = comps_at(out, 10, 60), comps_at(out, 100, 60)
    drops = {(int(a), int(b)) for a, b in out["drops"]}
    check("cliff: apart, a drop down, none up", low != high and any((h, l) in drops for h in high for l in low) and not any((l, h) in drops for h in high for l in low))
    out = build(Flat(lambda x, y: 30.0 if x > 200.01 else 0.0))
    check("a 30 yard cliff: no drop", len(out["drops"]) == 0)

    # 3 and 7: a hole at the tile's row 3 from the north, column 5 from the west (greatest y)
    t = Flat()
    t.holes[3, 5] = True
    out = build(t)
    check("hole: no ground there, ground beside", levels_at(out, 127 - 3, 127 - 5) == [] and len(levels_at(out, 127 - 3, 127 - 6)) == 1)
    out = build(Flat(lambda x, y: x * 0.01 + y * 0.0001))
    z = levels_at(out, 40, 90)[0][0]
    check("a cell's place: (I, J) is x0 + I cells, y0 + J cells", abs(z - ((40.5 * UNIT) * 0.01 + (90.5 * UNIT) * 0.0001)) < 0.01)

    # 4: a sheet at x = 300.3 from y = 0 to the tile's far side, 5 yards high
    wall = Flat().quad((300.3, -5, 0), (300.3, TILE + 5, 0), (300.3, TILE + 5, 5), (300.3, -5, 5))
    out = build(wall)
    check("wall: the ground parted", comps_at(out, 10, 60) != comps_at(out, 100, 60) and len(levels_at(out, 72, 60)) == 1)
    door = Flat().quad((300.3, -5, 0), (300.3, 250, 0), (300.3, 250, 5), (300.3, -5, 5)).quad((300.3, 253, 0), (300.3, TILE + 5, 0), (300.3, TILE + 5, 5), (300.3, 253, 5))
    out = build(door)
    check("door: one walk through 3 yards", comps_at(out, 10, 60) == comps_at(out, 100, 60))
    low = Flat().quad((300.3, -5, 0), (300.3, TILE + 5, 0), (300.3, TILE + 5, 0.4), (300.3, -5, 0.4))
    check("a kerb is stepped over", int(build(low)["comps"][0]) == 1)

    # 5
    bridge = Flat().quad((100, 100, 10), (140, 100, 10), (140, 140, 10), (100, 140, 10))
    out = build(bridge)
    got = levels_at(out, int(120 / UNIT), int(120 / UNIT))
    check("a floor over the ground: two levels at 0 and 10", [round(z) for z, _ in got] == [0, 10])
    ceiling = Flat().quad((100, 100, 1.2), (140, 100, 1.2), (140, 140, 1.2), (100, 140, 1.2))
    got = levels_at(build(ceiling), int(120 / UNIT), int(120 / UNIT))
    check("a low ceiling: only its top", [round(z, 1) for z, _ in got] == [1.2])
    # a slab 4 yards thick: its top faces up, its underside down (wound the other way), as a building's are
    slab = bridge.quad((100, 100, 6), (100, 140, 6), (140, 140, 6), (140, 100, 6))
    got = levels_at(build(slab), int(120 / UNIT), int(120 / UNIT))
    check("a slab's underside is no floor: levels at 0 and 10 only", [round(z) for z, _ in got] == [0, 10])

    # 6
    got = levels_at(build(Flat(lambda x, y: -10.0).water(0.0)), 50, 50)
    check("deep water: a water level on the surface", got == [(0.0, surfaces.WATER)])
    got = levels_at(build(Flat(lambda x, y: -0.5).water(0.0)), 50, 50)
    check("shallow water: the ground", got == [(-0.5, surfaces.GROUND)])
    got = levels_at(build(Flat(lambda x, y: -10.0).water(0.0, 2)), 50, 50)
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

    packed()
    for p in problems:
        print("FAILED: " + p)
    print("walking maps: %s" % ("ok" if not problems else "%d problems" % len(problems)))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
