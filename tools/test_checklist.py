"""Property tests for the checklist's ground: addon/Harvest_Checklist/Grid.lua.

    python -I tools/test_checklist.py [runs] [seed]      (needs `pip install lupa`)

Grid.lua runs under Lua 5.1 (as the game's). For random maps and path points:
  1. a cell called seen lies wholly within RADIUS of wherever the player stood: anywhere
     within the half thousandth the point was rounded by
  2. every cell lying wholly within the reach of the point is called seen
  3. Steps reads the "at" lines Harvest's Model.lua writes (map, x, y, as; "-" for none),
     each with its chunk's session header
     and no other line
  4. Nearest gives the n unseen cells nearest the player, nearest first, as a search of
     every cell does
  5. Runs (the fog) covers each unseen cell of a row's columns in view once, and no seen one
  7. Visit calls a seen cell complete exactly when friendly and enemy nameplates showed and
     reached all of it, else names each lack; Runs gives the runs inside a set too
  6. Tiles covers every cell with the walking maps' tiles, and Ground calls a cell ground
     exactly when a ground cell of a tile overlaps it
"""
import math
import os
import random
import sys

from lupa import lua51

HERE = os.path.dirname(os.path.abspath(__file__))
GRID = os.path.join(HERE, "..", "addon", "Harvest_Checklist", "Grid.lua")
MODEL = os.path.join(HERE, "..", "addon", "Harvest", "Model.lua")


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 300
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(1 << 30)
    rnd = random.Random(seed)
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute("Harvest = {}")
    G = lua.execute(open(GRID, encoding="utf-8").read())
    M = lua.execute(open(MODEL, encoding="utf-8").read())
    R, S = G.RADIUS, G.CELL
    problems = []

    def check(cond, what):
        if not cond:
            problems.append(what)

    for run in range(runs):
        if len(problems) > 10:
            break
        w, h = rnd.uniform(200, 11000), rnd.uniform(150, 7000)
        m = G.Map(w, h)
        cols, rows = int(m.cols), int(m.rows)
        check(cols == math.ceil(w / S) and rows == math.ceil(h / S), "run %d: the grid of %.0fx%.0f" % (run, w, h))

        def box(cell):
            row, col = divmod(cell, cols)
            return col * S, row * S, min((col + 1) * S, w), min((row + 1) * S, h)

        def farthest(px, py, b):
            x0, y0, x1, y1 = b
            return math.hypot(max(abs(x0 - px), abs(x1 - px)), max(abs(y0 - py), abs(y1 - py)))

        x, y = rnd.randint(0, 1000), rnd.randint(0, 1000)
        got = []
        G.Seen(m, x, y, lambda c: got.append(int(c)))
        px, py = x * w / 1000, y * h / 1000
        # 1: from every corner of the rounding box, the farthest any true place can be
        for cell in got:
            for dx in (-0.5, 0.5):
                for dy in (-0.5, 0.5):
                    check(farthest((x + dx) * w / 1000, (y + dy) * h / 1000, box(cell)) <= R + 1e-9,
                          "run %d: cell %d seen from %d,%d on %.0fx%.0f lies past the radius" % (run, cell, x, y, w, h))
        # 2: every cell wholly within reach, by a search of all of them near the point
        reach = R - math.sqrt(w * w + h * h) / 2000
        want = set()
        for row in range(max(0, int((py - 2 * R) // S)), min(rows, int((py + 2 * R) // S) + 1)):
            for col in range(max(0, int((px - 2 * R) // S)), min(cols, int((px + 2 * R) // S) + 1)):
                if farthest(px, py, box(row * cols + col)) <= reach:
                    want.add(row * cols + col)
        check(sorted(got) == sorted(want), "run %d: seen %s, wholly within reach %s" % (run, sorted(got), sorted(want)))
        # 3: the journal's lines
        recs = [{"kind": "at", "map": rnd.randint(1, 3000), "x": rnd.choice([None, rnd.randint(0, 1000)]),
                 "y": rnd.randint(0, 1000), "as": rnd.choice([None, "taxi", "ghost"])} for _ in range(5)]
        friendly, distance = rnd.choice(["0", "1"]), rnd.choice(["45", "45.000000", "30", "60"])
        lines = [M.Line(lua.table_from({"kind": "session", "time": 5, "nameplateShowFriendlyNpcs": friendly,
                                        "nameplateMaxDistance": distance}), 0),
                 M.Line(lua.table_from({"kind": "kill", "k": 1, "npc": 2, "map": 3, "x": 4, "y": 5}), 1)]
        lines += [M.Line(lua.table_from({k: v for k, v in r.items() if v is not None}), i + 2) for i, r in enumerate(recs)]
        steps = []
        G.Steps("\n".join(lines), lambda mp, sx, sy, sa, hd: steps.append(
            (mp, sx, sy, sa, hd["nameplateShowFriendlyNpcs"], hd["nameplateMaxDistance"])))
        check(steps == [(r["map"], r["x"], r["y"], r["as"], friendly, distance) for r in recs],
              "run %d: Steps read %s from %s" % (run, steps, recs))
        # 4: the nearest unseen cells, often past a crowd of seen ones round the player
        qx, qy = rnd.uniform(-50, w + 50), rnd.uniform(-50, h + 50)
        n = rnd.randint(1, 15)
        seen = set(rnd.sample(range(cols * rows), min(cols * rows, rnd.randint(0, 60))))
        if rnd.random() < 0.5:
            c0, r0 = int(qx // S), int(qy // S)
            seen |= {row * cols + col for row in range(r0 - 4, r0 + 5) for col in range(c0 - 4, c0 + 5)
                     if 0 <= col < cols and 0 <= row < rows}
        everyone = sorted((math.hypot((c % cols + 0.5) * S - qx, (c // cols + 0.5) * S - qy), c)
                          for c in range(cols * rows) if c not in seen)
        near = G.Nearest(m, lua.table_from({c: True for c in seen}), qx, qy, n)
        got_near = [(near[i]["d"], int(near[i]["cell"])) for i in range(1, len(near) + 1)]
        check([c for _, c in got_near] == [c for _, c in everyone[:n]],
              "run %d: nearest %s, all searched %s" % (run, got_near, everyone[:n]))
        for d, c in got_near:
            check(abs(d - math.hypot((c % cols + 0.5) * S - qx, (c // cols + 0.5) * S - qy)) < 1e-6, "run %d: cell %d's distance" % (run, c))
        # 5: the fog's runs along a row, within the columns in view, cover its unseen cells
        # there, each once, and no seen one
        row = rnd.randrange(rows)
        lo = rnd.randrange(cols)
        hi = rnd.randrange(lo, cols)
        lseen = lua.table_from({c: True for c in seen})
        fog = []
        G.Runs(m, lseen, row, lo, hi, lambda a, b: fog.append((int(a), int(b))))
        covered = [col for a, b in fog for col in range(a, b + 1)]
        check(covered == [col for col in range(lo, hi + 1) if row * cols + col not in seen],
              "run %d: row %d's runs in %d..%d %s" % (run, row, lo, hi, fog))
        check(all(fog[i][1] + 1 < fog[i + 1][0] for i in range(len(fog) - 1)), "run %d: runs %s touch" % (run, fog))
        veil = []
        G.Runs(m, lseen, row, lo, hi, lambda a, b: veil.append((int(a), int(b))), True)
        check([col for a, b in veil for col in range(a, b + 1)] == [col for col in range(lo, hi + 1) if row * cols + col in seen],
              "run %d: row %d's runs inside %s" % (run, row, veil))
        # 7: a seen cell is complete (missing 0) exactly when friendly and enemy plates showed
        # and reached all of it; else missing names each lack; Both keeps what two share
        plates = lua.table_from({"friendly": rnd.random() < 0.5, "enemies": rnd.random() < 0.7,
                                 "reach": rnd.choice([0, 20, 30, 40, 45, 60])})
        near = []
        G.Seen(m, x, y, lambda c: near.append(int(c)), min(R, plates.reach) if plates.reach else 0.001)
        visits = {}
        G.Visit(m, x, y, plates, lambda c, miss: visits.__setitem__(int(c), int(miss)))
        check(sorted(visits) == sorted(got), "run %d: Visit's cells are not Seen's" % run)
        for c, miss in visits.items():
            want_miss = (0 if plates.friendly else 1) + (0 if plates.enemies else 2) + (0 if c in near else 4)
            check(miss == want_miss, "run %d: cell %d missing %d, want %d (%s)" % (run, c, miss, want_miss, dict(plates)))
        a, b = rnd.randrange(8), rnd.randrange(8)
        check(G.Both(a, b) == (a & b), "run %d: Both(%d, %d)" % (run, a, b))
        # 6: the walking maps' tiles cover every cell, and a cell holds ground exactly when a
        # ground cell of a tile overlaps it (by a search of every ground cell)
        T = G.TILE
        top, left = rnd.uniform(-9000, 9000), rnd.uniform(-9000, 9000)
        covered = set()
        tiles = []
        G.Tiles(m, top, left, lambda x, y, cells: (tiles.append((x, y)), cells(lambda c: covered.add(int(c)))))
        check(covered == set(range(cols * rows)), "run %d: the tiles leave cells out" % run)
        C = rnd.choice([4, 8, 16])
        cs = T / C
        tx, ty = rnd.choice(tiles)
        x0, y0 = tx - T / 2, ty - T / 2
        cells_on = [rnd.random() < 0.3 for _ in range(C * C)]
        s = "".join("\1" if on else "\0" for on in cells_on)
        into = lua.table()
        G.Ground(m, top, left, s, x0, y0, cs, C, into)
        got_ground = {int(k) for k in into.keys()}
        want_ground = set()
        for i in range(C):
            for j in range(C):
                if not cells_on[i * C + j]:
                    continue
                v0, v1 = top - x0 - (i + 1) * cs, top - x0 - i * cs
                u0, u1 = left - y0 - (j + 1) * cs, left - y0 - j * cs
                for c in range(cols * rows):
                    bx0, by0, bx1, by1 = box(c)
                    if bx0 < u1 and u0 < bx1 and by0 < v1 and v0 < by1:
                        want_ground.add(c)
        check(got_ground == want_ground, "run %d: ground in %s, overlapped %s" % (run, sorted(got_ground - want_ground)[:5], sorted(want_ground - got_ground)[:5]))
    for p in problems:
        print("FAIL", p)
    print("%d runs, seed %d: %s" % (runs, seed, "ok" if not problems else "%d problems" % len(problems)))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
