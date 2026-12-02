"""Property tests for the checklist's ground: tools/harvest.py's cells (what `harvest.py
checklist` writes) and addon/Harvest_Checklist/Grid.lua (what the game reads live).

    python -I tools/test_checklist.py [runs] [seed]      (needs `pip install lupa`)

For random maps and path points, these must hold:
  1. a cell called seen lies wholly within RADIUS of wherever the player stood: anywhere
     within the half thousandth the point was rounded by
  2. every cell lying wholly within the reach of the point is called seen
  3. Grid.lua sees the very cells harvest.py does, reads back the runs harvest.py writes,
     and reads the "at" lines Harvest's Model.lua writes (map, x, y, as; "-" for none)
  4. Grid.Nearest gives the n unseen cells nearest the player, nearest first, as a search
     of every cell does
  5. the Tasks.lua harvest.py writes loads in Lua as the maps and cells it was given
"""
import math
import os
import random
import sys

from lupa import luajit21

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import harvest  # noqa: E402

GRID = os.path.join(HERE, "..", "addon", "Harvest_Checklist", "Grid.lua")
MODEL = os.path.join(HERE, "..", "addon", "Harvest", "Model.lua")


def cell_box(cell, w, h):
    cols, _ = harvest.grid(w, h)
    row, col = divmod(cell, cols)
    s = harvest.CELL
    return col * s, row * s, min((col + 1) * s, w), min((row + 1) * s, h)


def farthest(px, py, box):
    x0, y0, x1, y1 = box
    return math.hypot(max(abs(x0 - px), abs(x1 - px)), max(abs(y0 - py), abs(y1 - py)))


def check(cond, problems, what):
    if not cond:
        problems.append(what)


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 300
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(1 << 30)
    rnd = random.Random(seed)
    lua = luajit21.LuaRuntime(unpack_returned_tuples=True)
    lua.execute("Harvest = {}")
    G = lua.execute(open(GRID, encoding="utf-8").read())
    M = lua.execute(open(MODEL, encoding="utf-8").read())
    problems = []
    for run in range(runs):
        if len(problems) > 10:
            break
        w, h = rnd.uniform(200, 11000), rnd.uniform(150, 7000)
        cols, rows = harvest.grid(w, h)
        tasks = lua.table_from({"radius": harvest.RADIUS})
        m = lua.table_from({"w": w, "h": h, "cols": cols, "rows": rows})
        x, y = rnd.randint(0, 1000), rnd.randint(0, 1000)
        got = harvest.seen_from(x, y, w, h)
        px, py = x * w / 1000, y * h / 1000
        reach = harvest.RADIUS - math.sqrt(w * w + h * h) / 2000
        # 1: from every corner of the rounding box (the farthest any true place can be)
        for cell in got:
            box = cell_box(cell, w, h)
            for dx in (-0.5, 0.5):
                for dy in (-0.5, 0.5):
                    tx, ty = (x + dx) * w / 1000, (y + dy) * h / 1000
                    check(farthest(tx, ty, box) <= harvest.RADIUS + 1e-9, problems,
                          "run %d: cell %d seen from %d,%d on %.0fx%.0f lies past the radius" % (run, cell, x, y, w, h))
        # 2: every cell wholly within reach, by a search of all of them near the point
        want = set()
        s = harvest.CELL
        for row in range(max(0, int((py - 2 * harvest.RADIUS) // s)), min(rows, int((py + 2 * harvest.RADIUS) // s) + 1)):
            for col in range(max(0, int((px - 2 * harvest.RADIUS) // s)), min(cols, int((px + 2 * harvest.RADIUS) // s) + 1)):
                if farthest(px, py, cell_box(row * cols + col, w, h)) <= reach:
                    want.add(row * cols + col)
        check(set(got) == want, problems, "run %d: seen %s, wholly within reach %s" % (run, sorted(got), sorted(want)))
        # 3: Grid.lua's cells, runs and journal lines
        lua_got = []
        G.Seen(tasks, m, x, y, lambda c: lua_got.append(int(c)))
        check(sorted(lua_got) == sorted(got), problems, "run %d: Grid.Seen %s, harvest.py %s" % (run, sorted(lua_got), sorted(got)))
        cells = set(rnd.sample(range(cols * rows), min(cols * rows, rnd.randint(0, 60))))
        cells |= {c + 1 for c in list(cells)[:10] if c + 1 < cols * rows}  # some runs longer than one
        flat = harvest.runs(cells)
        back = G.Runs(lua.table_from(flat))
        check({int(k) for k in back.keys()} == cells, problems, "run %d: runs %s read back other cells" % (run, flat))
        recs = [{"kind": "at", "map": rnd.randint(1, 3000), "x": rnd.choice([None, rnd.randint(0, 1000)]),
                 "y": rnd.randint(0, 1000), "as": rnd.choice([None, "taxi", "ghost"])} for _ in range(5)]
        text = "\n".join([M.Line(lua.table_from({"kind": "session", "time": 5}), 0),
                          M.Line(lua.table_from({"kind": "kill", "k": 1, "npc": 2, "map": 3, "x": 4, "y": 5}), 1)]
                         + [M.Line(lua.table_from({k: v for k, v in r.items() if v is not None}), i + 2) for i, r in enumerate(recs)])
        steps = []
        G.Steps(text, lambda mp, sx, sy, sa: steps.append((mp, sx, sy, sa)))
        want_steps = [(r["map"], r["x"], r["y"], r["as"]) for r in recs]
        check(steps == want_steps, problems, "run %d: Steps read %s from %s" % (run, steps, recs))
        # 4: the nearest unseen cells
        qx, qy = rnd.uniform(-50, w + 50), rnd.uniform(-50, h + 50)
        n = rnd.randint(1, 15)
        seen = set(cells)
        # often a crowd of seen cells round the player, so the search must go out past them
        if rnd.random() < 0.5:
            c0, r0 = int(qx // s), int(qy // s)
            for row in range(r0 - 4, r0 + 5):
                for col in range(c0 - 4, c0 + 5):
                    if 0 <= col < cols and 0 <= row < rows:
                        seen.add(row * cols + col)
        everyone = []
        for cell in range(cols * rows):
            if cell not in seen:
                row, col = divmod(cell, cols)
                everyone.append((math.hypot((col + 0.5) * s - qx, (row + 0.5) * s - qy), cell))
        everyone.sort()
        near = G.Nearest(tasks, m, lua.table_from({c: True for c in seen}), qx, qy, n)
        got_near = [(near[i]["d"], int(near[i]["cell"])) for i in range(1, len(near) + 1)]
        check([c for _, c in got_near] == [c for _, c in everyone[:n]], problems,
              "run %d: nearest %s, all searched %s" % (run, got_near, everyone[:n]))
        for (d, c) in got_near:
            row, col = divmod(c, cols)
            check(abs(d - math.hypot((col + 0.5) * s - qx, (row + 0.5) * s - qy)) < 1e-6, problems, "run %d: cell %d's distance" % (run, c))
    # 5: the file as written, loaded
    maps = {1411: (5287.5, 3525.0), 1454: (1402.0833, 934.7222)}
    seen = {1411: {0, 1, 2, 9, 500}, 1454: set()}
    text = harvest.tasks_lua("abc", 7, maps, seen, now=1)
    lua.execute(text)
    t = lua.globals().HarvestTasks
    check(t.seq == 7 and t.install == "abc" and t.radius == harvest.RADIUS, problems, "Tasks.lua's head")
    for mp, (w, h) in maps.items():
        e = t.maps[mp]
        check((e.w, e.h, e.cols, e.rows) == (w, h) + harvest.grid(w, h), problems, "Tasks.lua map %d's size" % mp)
        check({int(k) for k in G.Runs(e.seen).keys()} == seen[mp], problems, "Tasks.lua map %d's cells" % mp)
    for p in problems:
        print("FAIL", p)
    print("%d runs, seed %d: %s" % (runs, seed, "ok" if not problems else "%d problems" % len(problems)))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
