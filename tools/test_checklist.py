"""Property tests for the checklist: its ground (addon/Harvest_Checklist/Grid.lua), its reading of
Harvest's journal (Records.lua) and where its creatures stand (Places.lua).

    python -I tools/guard.py tools/test_checklist.py [runs] [seed]      (needs `pip install lupa`)

They run under Lua 5.1 (as the game's). For random maps and path points:
  1. a cell called seen lies wholly within REACH of wherever the player stood: anywhere
     within the half thousandth the point was rounded by
  2. every cell lying wholly within the reach of the point is called seen
  3. Records reads back every line Harvest's Model.lua writes as the record it was, with its
     session header's time plus its offset, an older schema's line by that schema's fields,
     the same whether at once or in parts;
     Cell gives the cell holding a point
  4. Nearest gives the n unseen cells nearest the player, nearest first, as a search of
     every cell does
  5. Fog covers each quarter of each unseen cell of a row's columns in view once, and no seen
     one, each by the kind its three neighbours toward that corner give, only solid and edgeY
     pieces longer than a quarter, and no two such pieces of a kind touching
  7. Visit calls a seen cell whole (missing nothing) exactly under the measurements' settings
     (every plate kind, off the screen too, schema 13 on, reaching SETTING), else names each lack;
     Path never sees a point within WINDOW seconds of a burst of plate edges, and sees every other
  6. Exhaustive overlaps give the same local rank, first foreign owner (including unknown),
     stacked levels and ordered floor patches as Ground, across missing surfaces and mixed owners.
  11. Lifted calls a level's patch seen from a path point only when all of the patch lies within
     the reach, in 3D, of anywhere the player stood (the point's rounding, the height's error),
     and does call it seen from a point standing on it; schema 8's at line reads with its height
  12. Checklist.lua, on stand-ins of the game and of the walking maps (Sources.Ground) giving the levels'
     heights: a stacked cell's patches are each seen exactly when a path point with a height,
     read back from the journal or live, came within reach of it (Lifted), its levels answered
     when the last is, at that point's time; without heights in the walking maps, levels unknown
For random records of what Harvest saw:
  13. a record bounds a creature's distance by what it read (the plates' reach, the interaction
     distances, the spell ranges): Region never loses a point every bound allows and is nil
     only when no point is allowed; its true shape (Shape) holds every allowed point and no square
     every bound rules out, InShape, ShapeNear and ShapeFar answer by its squares, its Outline runs along its
     edge, Heat counts the shapes holding each square, ShapeWithin is containment of squares; a
     creature standing still is one spot where it stood from its
     edges, one that moved is called moved and never a spot or an area (where it may be is
     T.Tiers': the room it keeps to inside its Weakly ground, the far ground never holding it never
     Sure); a life one GUID names in two UI sessions is one life
  15. a plate missing where the player walked never cuts a creature's place (measured: a creature
     standing within 25.6 yd often has none; Places.lua's header); a glimpse of a life bounds that
     life, a pulled one is never placed where it was dragged
  9. T.Add (Places.lua) says a change exactly when the facts changed, and the facts from the
     records as Harvest hands them over equal those from the same records written and read back;
     Sources.lua with no walking maps installed answers nothing (no ground, no reach)
  10. no Lua file of the addon but Sources.lua names another addon (the .toc declares what Sources.lua
     reads, wc-dev check-deps; what the tab shows, never "complete",
     is tools/test_checklist_window.py's)
"""
import glob
import heapq
import math
import os
import random
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402 (Lua 5.1 as the client runs it; CPU_MS, the work a slice did)
import guard  # noqa: E402 (16: the process's memory, run to run)

from wowsim.compendium import (  # noqa: E402,F401
    ADDON, BACKGROUND, CALM, CANON, GRID, HERE, MODEL, SCHEMA, TRUSTED, WHAT,
    install_stage,
    fold_world, ids, plain, record, to_lua,
)
# 16: the most the process may grow from its first runs to its last (a run keeps nothing: the
# allocator's own slack is a few MB; a leak of a run's state grew one to 14 GB, 2026-12-05)
GROWTH_MB = 64

def paired_samples(lua, G):
    """Fold two neighboring samples into one display cell. Enumerate outcomes; no skipped reads in the oracle."""
    m, nop = G.Map(4, 4), lua.eval("function() end")
    variants = [(0, 0, None, None)] + [(v, spread, heights, owner)
        for v in (1, 2, 3) for spread, heights in ((45, None), (46, None), (46, []), (46, [0, 7]))
        for owner in (None, False, 77, 78)]
    for a in variants:
        for b in variants:
            result = to_lua(lua, {"best": {}, "elsewhere": {}, "levels": {}})
            samples = [a, b]
            reads = []
            def owner(e, so):
                i = 0 if e > 1 else 1
                reads.append(i)
                return samples[i][3]
            floors = to_lua(lua, {i+1:q[2] for i,q in enumerate(samples)})
            G.Ground(m, 2, 2, bytes([a[0],b[0],0,0]), 0, 0, 1, 2, bytes([a[1],b[1],0,0]),
                     45, result, floors, owner, nop)
            local = [q for q in samples if q[0] and q[3] is None]
            foreign = [q[3] for q in samples if q[0] and q[3] is not None]
            kind = min((q[0] for q in local), default=4 if foreign else 5)
            assert G.Kind(result, 0) == ("ground","water","unreachable","elsewhere","none")[kind-1], samples
            assert result.elsewhere[0] == (foreign[0] if not local and foreign else None), samples
            stacked = [q for q in local if q[0] in (1,2) and q[1] > 45]
            assert bool(result.levels[0]) == bool(stacked), samples
            patches = plain(result.floors[0]) if result.floors else []
            assert [(p["e"],p["z"]) for p in patches] == [(1.5-i,z) for i,q in enumerate(samples)
                    if q in stacked for z in (q[2] or [])], samples
            if a == b == (1,45,None,None):
                assert reads == [0], "dominated ground cannot need another map lookup"
            if a[3] is not None and b[0]:
                assert reads == [0,1], "no foreign sample rules out a local one later"


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 300
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(1 << 30)
    rnd = random.Random(seed)
    # said first: a run stopped part way (its memory limit, a hang) is run again by its seed
    print("test_checklist: %d runs, seed %d (python -I tools/guard.py tools/test_checklist.py %d %d)" % (runs, seed, runs, seed), flush=True)
    lua = luagame.runtime()
    lua.execute("Harvest = {}")
    M = lua.execute(open(MODEL, encoding="utf-8").read())
    G = lua.execute(open(GRID, encoding="utf-8").read())
    lua.execute(open(os.path.join(ADDON, "Sources.lua"), encoding="utf-8").read())
    Rec = lua.execute(open(os.path.join(ADDON, "Records.lua"), encoding="utf-8").read())
    Rules = lua.execute(open(os.path.join(ADDON, "Places.lua"), encoding="utf-8").read())
    KINDS = lua.eval("function(G, into, n) local out = {} for c = 0, n - 1 do out[c + 1] = G.Kind(into, c) end"
                     " return table.concat(out, ',') end")
    TILES = lua.eval("function(G, m, top, left) local out = {} G.Tiles(m, top, left, function(x, y, cells) local got = {}"
                     " cells(function(c) got[#got + 1] = c end) out[#out + 1] = { x, y, table.concat(got, ',') } end) return out end")
    paired_samples(lua, G)
    R, S = G.REACH, G.CELL
    problems = []

    def check(cond, what):
        if not cond:
            problems.append(what[:1500])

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
        G.Seen(m, x, y, lambda c, *_: got.append(int(c)))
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
        # 3: the journal's lines read back as the records they were
        recs = [record(rnd, rnd.randint(1, 3000), rnd.randint(1, 20), rnd.randint(100, 120)) for _ in range(rnd.randint(0, 60))]
        friendly, distance = rnd.choice(["0", "1"]), rnd.choice(["45", "45.000000", "30", "60"])
        head = {"kind": "session", "time": 5, "schema": SCHEMA, "nameplateShowFriendlyNpcs": friendly, "nameplateMaxDistance": distance}
        dts = sorted(rnd.randint(0, 900) for _ in recs)
        text = "\n".join([M.Line(to_lua(lua, head), 0)] + [M.Line(to_lua(lua, r), dt) for r, dt in zip(recs, dts)])
        lines = []
        Rec.Read(text, lambda r, t: lines.append((plain(r), t)))
        want = [(dict(head), 5)] + [({k: v for k, v in r.items() if v is not None}, 5 + dt) for r, dt in zip(recs, dts)]
        check(lines == want, "run %d: Records read %s, wrote %s" % (run, lines, want))
        (read, progress), parts, stops, seen = Rec.Reader(text), [], [0], [0]
        while not read(lambda r, t: parts.append((plain(r), t)), lambda: rnd.random() < 0.5 and not stops.append(1)):
            # the reader's progress (the tabs' waiting bar): bytes read, never back, within the text
            check(seen[-1] <= progress() <= len(text.encode()), "run %d: a reader's progress %d after %d" % (run, progress(), seen[-1]))
            seen.append(progress())
        check(parts == want, "run %d: Records read in %d parts %s" % (run, len(stops), parts))
        check(progress() == len(text.encode()), "run %d: a read reader's progress %d of %d bytes" % (run, progress(), len(text.encode())))
        if run == 0:
            check_flags(lua, M, Rec, check)
        old = []
        Rec.Read("0 session time=7\n3 unit plate 3242 12 normal 2 - 1413 501 499\n4 can 1 4 1 1", lambda r, t: old.append((plain(r), t)))
        check(old == [({"kind": "session", "time": 7}, 7), ({"kind": "unit", "via": "plate", "npc": 3242, "level": 12, "class": "normal",
               "reaction": 2, "map": 1413, "x": 501, "y": 499}, 10)], "run %d: an old schema's line read as %s" % (run, old))
        old = []
        Rec.Read("0 session schema=8 time=7\n3 at 1454 500 420 - 17.1 0.02\n4 at 1454 500 430 - - -", lambda r, t: old.append(plain(r)))
        Rec.Read("0 session schema=7 time=7\n3 at 1454 500 420 -", lambda r, t: old.append(plain(r)))
        at = {"kind": "at", "map": 1454, "x": 500, "y": 420}
        check(old[1:3] == [dict(at, z=17.1, ze=0.02), dict(at, y=430)] and old[4] == at, "run %d: at lines read as %s" % (run, old))
        ex, sy = rnd.uniform(-5, w + 5), rnd.uniform(-5, h + 5)
        c = G.Cell(m, ex, sy)
        if 0 <= ex <= w and 0 <= sy <= h:
            bx0, by0, bx1, by1 = box(int(c))
            check(bx0 <= ex <= bx1 + 1e-9 and by0 <= sy <= by1 + 1e-9, "run %d: Cell %s does not hold %.1f,%.1f" % (run, c, ex, sy))
        else:
            check(c is None, "run %d: Cell %s off the map" % (run, c))
        # 4: the nearest unseen cells, often past a crowd of seen ones round the player
        qx, qy = rnd.uniform(-50, w + 50), rnd.uniform(-50, h + 50)
        n = rnd.randint(1, 15)
        seen = set(rnd.sample(range(cols * rows), min(cols * rows, rnd.randint(0, 60))))
        if rnd.random() < 0.5:
            c0, r0 = int(qx // S), int(qy // S)
            seen |= {row * cols + col for row in range(r0 - 4, r0 + 5) for col in range(c0 - 4, c0 + 5)
                     if 0 <= col < cols and 0 <= row < rows}
        # (the n nearest of every cell: the order sorting them all gives, without sorting them all)
        everyone = heapq.nsmallest(n, ((math.hypot((c % cols + 0.5) * S - qx, (c // cols + 0.5) * S - qy), c)
                                       for c in range(cols * rows) if c not in seen))
        near = G.Nearest(m, lua.table_from({c: True for c in seen}), qx, qy, n)
        got_near = [(near[i]["d"], int(near[i]["cell"])) for i in range(1, len(near) + 1)]
        check([c for _, c in got_near] == [c for _, c in everyone[:n]],
              "run %d: nearest %s, all searched %s" % (run, got_near, everyone[:n]))
        for d, c in got_near:
            check(abs(d - math.hypot((c % cols + 0.5) * S - qx, (c // cols + 0.5) * S - qy)) < 1e-6, "run %d: cell %d's distance" % (run, c))
        # 5: the fog's pieces along a row's two halves, within the columns in view: each quarter
        # of each unseen cell there once, of the kind its neighbours toward that corner give, and
        # no seen one; only solid and edgeY pieces span quarters, and no two of a kind touch
        row = rnd.randrange(rows)
        lo = rnd.randrange(cols)
        hi = rnd.randrange(lo, cols)
        lseen = lua.table_from({c: True for c in seen})

        def walked(col, r):
            return 0 <= col < cols and 0 <= r < rows and r * cols + col in seen
        pieces = []
        G.Fog(m, lseen, row, lo, hi, lambda half, a, b, k, right: pieces.append((int(half), int(a), int(b), k, bool(right))))
        for half in (0, 1):
            dy = -1 if half == 0 else 1
            want = {}
            for col in range(lo, hi + 1):
                if walked(col, row):
                    continue
                for side in (0, 1):
                    dx = -1 if side == 0 else 1
                    s_, v_, d_ = walked(col + dx, row), walked(col, row + dy), walked(col + dx, row + dy)
                    k = "mitre" if s_ and v_ else "edgeX" if s_ else "edgeY" if v_ else "round" if d_ else "solid"
                    want[2 * col + side] = (k, side == 1 and k in ("edgeX", "mitre", "round"))
            drawn, mine = {}, [p for p in pieces if p[0] == half]
            for _, a, b, k, right in mine:
                check(a == b or k in ("solid", "edgeY"), "run %d: a %s piece over quarters %d..%d" % (run, k, a, b))
                for q in range(a, b + 1):
                    check(q not in drawn, "run %d: quarter %d drawn twice" % (run, q))
                    drawn[q] = (k, right and k != "solid" and k != "edgeY")
            check(drawn == want, "run %d: row %d half %d's fog in %d..%d: %s, want %s" % (run, row, half, lo, hi, sorted(drawn.items()), sorted(want.items())))
            check(all(not (mine[i][2] + 1 == mine[i + 1][1] and mine[i][3] == mine[i + 1][3] and mine[i][3] in ("solid", "edgeY"))
                      for i in range(len(mine) - 1)), "run %d: fog pieces %s touch" % (run, mine))
        # 7: a seen cell is whole (missing 0) exactly under the measurements' settings (G.Trusted):
        # friendly, enemy and minor enemies' plates, always, off the screen too (schema 13 on),
        # reaching SETTING; else missing names each lack; Both keeps what two share; a header
        # without a setting lacks it
        header = {name: rnd.choice(["0", "1", "1", None]) for name in
                  ("nameplateShowFriendlyNpcs", "nameplateShowEnemies", "nameplateShowEnemyMinus", "nameplateShowAll",
                   "nameplateShowOffscreen")}
        header["nameplateMaxDistance"] = rnd.choice(["0", "20", "30", "40", "45", "60", None])
        header["schema"] = rnd.choice(["8", "12", "13", "17", None])
        plates = G.Plates(lua.table_from({k: v for k, v in header.items() if v is not None}))
        offscreen = header["nameplateShowOffscreen"] == "1" and int(header["schema"] or 0) >= 13
        every = offscreen and all(header[n] == "1" for n in ("nameplateShowFriendlyNpcs", "nameplateShowEnemies",
                                                              "nameplateShowEnemyMinus", "nameplateShowAll"))
        far = int(header["nameplateMaxDistance"] or 0) < 45
        check(bool(G.Every(plates)) == every, "run %d: Every(%s)" % (run, header))
        check(bool(G.Trusted(plates)) == (every and not far), "run %d: Trusted(%s)" % (run, header))
        visits = {}
        G.Visit(m, x, y, plates, lambda c, miss: visits.__setitem__(int(c), int(miss)))
        check(sorted(visits) == sorted(got), "run %d: Visit's cells are not Seen's" % run)
        for c, miss in visits.items():
            want_miss = ((0 if header["nameplateShowFriendlyNpcs"] == "1" else 1) + (0 if header["nameplateShowEnemies"] == "1" else 2)
                         + (4 if far else 0) + (0 if header["nameplateShowEnemyMinus"] == "1" else 8)
                         + (0 if header["nameplateShowAll"] == "1" else 16) + (0 if offscreen else 32))
            check(miss == want_miss, "run %d: cell %d missing %d, want %d (%s)" % (run, c, miss, want_miss, dict(plates)))
            check((miss == 0) == bool(G.Trusted(plates)), "run %d: whole without the measurements' settings" % run)
        # 7b: the path through G.Path: a point within WINDOW seconds of a burst (BURST plate edges in
        # BURST_MS) is never seen; every other point is, once a record WINDOW past it came (or at the end)
        seen_pts, path = [], None
        path = G.Path(lambda p: seen_pts.append(int(p.n)) or True)
        t, ms, bursts, pts = 1000, 500000, [], []
        for i in range(60):
            t += rnd.choice([0, 0, 1, 1, 2, 4])
            ms += rnd.randint(200, 400)
            if rnd.random() < 0.15:
                start = ms
                for k in range(int(G.BURST)):
                    path.edge(t, start + k * rnd.randint(1, int(G.BURST_MS) // int(G.BURST)))
                ms = start + int(G.BURST_MS)
                bursts.append(t)
            elif rnd.random() < 0.3:
                path.edge(t, ms)
            else:
                pts.append((i, t))
                path.point(t, lua.table_from({"n": i}))
            path.flush(t)
        path.flush()
        want_pts = [i for i, pt in pts if not any(abs(b - pt) <= int(G.WINDOW) for b in bursts)]
        check(seen_pts == want_pts, "run %d: path points seen %s, want %s (bursts at %s)" % (run, seen_pts, want_pts, bursts))
        check(int(path.dropped) == len(pts) - len(want_pts), "run %d: path dropped %d" % (run, int(path.dropped)))
        a, b = rnd.randrange(64), rnd.randrange(64)
        check(G.Both(a, b) == (a & b), "run %d: Both(%d, %d)" % (run, a, b))
        # 6: the walking maps' tiles cover every cell, and a cell is in a value's set exactly when
        # a tile cell of that value overlaps it, in levels exactly when a ground or water one
        # spread more than the level does (by a search of every tile cell)
        T = G.TILE
        top, left = rnd.uniform(-9000, 9000), rnd.uniform(-9000, 9000)
        covered = set()
        tiles = []
        # (each tile's cells gathered in Lua, a string a tile: a Python call a cell was seconds a run)
        for tile in TILES(G, m, top, left).values():
            tiles.append((tile[1], tile[2]))
            covered.update(map(int, filter(None, tile[3].split(","))))
        check(covered == set(range(cols * rows)), "run %d: the tiles leave cells out" % run)
        check(tiles == sorted(tiles, reverse=True), "run %d: tiles out of north-to-south, west-to-east order" % run)
        C = rnd.choice([4, 8, 16])
        cs = T / C
        tx, ty = rnd.choice(tiles)
        x0, y0 = tx - T / 2, ty - T / 2
        values = [rnd.choice([0, 0, 0, 1, 2, 3]) for _ in range(C * C)]
        spreads = [rnd.choice([0, 10, 44, 45, 46, 120, 255]) for _ in range(C * C)]
        level = 45
        sets = ("ground", "water", "missed", "levels")
        into = lua.table_from({k: lua.table() for k in ("best", "levels", "elsewhere")})
        given = rnd.random() < 0.5
        floors = {p: [rnd.uniform(-50, 300) for _ in range(rnd.randint(1, 3))] for p in range(1, C * C + 1) if spreads[p - 1]}
        # Include neighboring territories, unknown owner and queried but unassigned points.
        owners = [rnd.choice([None, None, 77, 78, False]) for _ in range(C * C)]
        own = (lambda e, so: owners[int((top-x0-so)/cs)*C + int((left-y0-e)/cs)]) if run % 4 else None
        # Suspend at every populated tile row, then compare all classifications with the independent geometric oracle.
        paint = lua.eval("""function(...) local args={...}; local co=coroutine.create(function()
            HarvestChecklist.Grid.Ground(unpack(args,1,14)) end); args[14]=coroutine.yield
            repeat local ok,err=coroutine.resume(co);assert(ok,err) until coroutine.status(co)=='dead' end""")
        paint(m, top, left, bytes(values), x0, y0, cs, C, bytes(spreads), level, into, to_lua(lua, floors) if given else None, own)
        patches = {int(c): [(round(q["e"], 6), round(q["s"], 6), q["z"], q["r"]) for q in plain(l)] for c, l in (into.floors or lua.table()).items()}
        want_patches = {}
        want = {k: set() for k in sets}
        got_away = {int(c): v for c, v in (into.elsewhere or lua.table()).items()}
        want_away = {}
        for i in range(C):
            for j in range(C):
                v = values[i * C + j]
                if not v:
                    continue
                v0, v1 = top - x0 - (i + 1) * cs, top - x0 - i * cs
                u0, u1 = left - y0 - (j + 1) * cs, left - y0 - j * cs
                away = owners[i * C + j] if own is not None else None
                # every cell within a cell's side of the ground cell, each tested exactly
                for row in range(max(0, int(v0 // S) - 1), min(rows, int(v1 // S) + 2)):
                    for col in range(max(0, int(u0 // S) - 1), min(cols, int(u1 // S) + 2)):
                        bx0, by0, bx1, by1 = box(row * cols + col)
                        if bx0 < u1 and u0 < bx1 and by0 < v1 and v0 < by1:
                            if away is not None:
                                want_away.setdefault(row * cols + col, away)
                                continue
                            want[sets[v - 1]].add(row * cols + col)
                            if v != 3 and spreads[i * C + j] > level:
                                want["levels"].add(row * cols + col)
                                if given:
                                    want_patches.setdefault(row * cols + col, []).extend(
                                        (round((u0 + u1) / 2, 6), round((v0 + v1) / 2, 6), z, cs / math.sqrt(2)) for z in floors[i * C + j + 1])
        ranks = {c: rank for rank in (3, 2, 1) for c in want[sets[rank-1]]}
        check(dict(into.best.items()) == ranks, "run %d: wrong local precedence" % run)
        check(set(into.levels.keys()) == want["levels"], "run %d: wrong stacked levels" % run)
        check(got_away == {c:v for c,v in want_away.items() if c not in ranks}, "run %d: wrong foreign owners" % run)
        check(patches == want_patches,
              "run %d: the levels' patches %s, want %s" % (run, sorted(patches)[:5], sorted(want_patches)[:5]))
        # 11: a patch called seen lies within reach of every place the player could have stood
        reach, side = rnd.choice([30, 45]), rnd.choice([4.17, 2, 8])
        patch = {"e": rnd.uniform(0, w), "s": rnd.uniform(0, h), "z": rnd.uniform(-20, 80), "r": side / math.sqrt(2)}
        px, py = rnd.randint(0, 1000), rnd.randint(0, 1000)
        if rnd.random() < 0.7:
            px = min(1000, max(0, round((patch["e"] + rnd.uniform(-40, 40)) / w * 1000)))
            py = min(1000, max(0, round((patch["s"] + rnd.uniform(-40, 40)) / h * 1000)))
        pz, ze = round(patch["z"] + rnd.uniform(-50, 50), 1), rnd.choice([None, 0, 0.02, 1.5])
        lifted = G.Lifted(m, px, py, pz, ze, reach, to_lua(lua, patch))
        if lifted:
            for dx in (-0.5, 0.5):
                for dy in (-0.5, 0.5):
                    for dz in (-1, 1):
                        for ce in (-side / 2, side / 2):
                            for cn in (-side / 2, side / 2):
                                d = math.sqrt(((px + dx) * w / 1000 - patch["e"] - ce) ** 2 + ((py + dy) * h / 1000 - patch["s"] - cn) ** 2
                                              + (pz + dz * ((ze or 0) + 0.05) - patch["z"]) ** 2)
                                check(d <= reach + 1e-9, "run %d: patch %s lifted from %s,%s,%s (error %s) lies %.2f yd off" % (
                                    run, patch, px, py, pz, ze, d))
        on = G.Lifted(m, patch["e"] / w * 1000, patch["s"] / h * 1000, patch["z"], 0.02, reach, to_lua(lua, patch))
        check(on or math.sqrt(w * w + h * h) / 2000 + patch["r"] + 0.07 > reach, "run %d: a patch stood on is not lifted" % run)
        # (every cell's kind in one call: a call a cell was most of the test's time)
        kinds = KINDS(G, into, cols * rows).split(",")
        for c in range(cols * rows):
            want_kind = ("ground" if c in want["ground"] else "water" if c in want["water"]
                         else "unreachable" if c in want["missed"] else "elsewhere" if c in want_away else "none")
            if kinds[c] != want_kind:
                check(False, "run %d: cell %d is %s, want %s" % (run, c, kinds[c], want_kind))
    # 16: nothing grows from run to run (a run's facts, solves and states are dropped after it): the
    # Lua heap and the process's memory taken after the first runs and after the last
    def grown(what, first, last, lua_first=None, lua_last=None):
        check(last - first <= GROWTH_MB, "16: %s grew %.0f MB over its runs (%.0f -> %.0f MB of the process)" % (what, last - first, first, last))
        if lua_first is not None:
            check(lua_last - lua_first <= GROWTH_MB / 8, "16: %s: the Lua heap grew %.1f MB over them" % (what, lua_last - lua_first))
    heap = lua.eval('function() collectgarbage("collect") collectgarbage("collect") return collectgarbage("count") / 1024 end')
    marks = {}
    for run in range(runs):
        if len(problems) > 10:
            break
        if run == min(10, runs - 1):
            marks["facts"] = (guard.used_mb(), heap())
        facts(lua, M, Rec, Rules, random.Random(rnd.randrange(1 << 30)), run, check)
    if "facts" in marks:
        grown("the facts' runs", marks["facts"][0], guard.used_mb(), marks["facts"][1], heap())
    # 13: a sighting not by its plate bounds its creature by the interaction distances (Harvest's
    # `near` bits: within each set, past each not), only under trusted settings (an untrusted
    # session's readings place nothing, the player, 2026-12-04); a plate's sighting is its life's
    # "in" edge, which places it (no sighting of its own); one with no bound on how far is no place
    n1, n2 = Rules.NEAR[1], Rules.NEAR[2]
    for via, near, trusted, want in (("target", 9, True, (n2[1], n1[2])), ("target", 9, False, None),
                                     ("plate", None, True, None), ("plate", 9, True, None), ("mouse", 0, True, None),
                                     ("soft", 15, True, (0, n2[2])), ("mouse", 15, False, None)):
        f = Rules.Facts()
        head = dict(TRUSTED) if trusted else dict(TRUSTED, nameplateShowOffscreen="0")
        Rules.Add(f, lua.table_from(head), 1, "s", 45)
        rec = dict(CALM, kind="unit", via=via, npc=9, map=7, x=1, y=2)
        if near is not None:
            rec["near"] = near
        Rules.Add(f, lua.table_from(rec), 100, "s", 45)
        got = lua.eval("function(f) local l = f.sights[9] and f.sights[9][7] and f.sights[9][7][1] return l and l.lo, l and l.hi end")(f)
        got = None if got[0] is None else tuple(got)
        check(got == want, "13: %s seen with near %s, trusted %s, bounds %s, want %s" % (via, near, trusted, got, want))
    regions(lua, G, Rules, rnd, check)
    known_regions(lua, G, Rules, rnd, check)
    absences(lua, G, Rules, rnd, check)
    occupancy(lua, G, Rules, rnd, check)
    kept_looks(lua, G, Rules, rnd, check)
    hold_snapshots(lua, G, Rules, rnd, check)
    plate_samples(check)
    inside(check)
    for run in range(max(4, runs // 50)):
        live_read(random.Random(rnd.randrange(1 << 30)), run, check)
    states = set()
    for run in range(max(10, runs // 10)):
        if run == 5:
            marks["stacked"] = guard.used_mb()
        states |= stacked(random.Random(rnd.randrange(1 << 30)), run, check)
    grown("the stacked runs (a Lua state each)", marks["stacked"], guard.used_mb())
    check(states == {"open", "answered", "unknown"}, "12: the stacked cells drawn were only %s" % sorted(states))
    # 8: Sources with no walking maps installed answers nothing
    lua.execute("issecretvalue = nil C_AddOns = { GetAddOnInfo = function(name) return name, nil, nil, false, 'MISSING' end }")
    lua.execute(open(os.path.join(ADDON, "Game.lua"), encoding="utf-8").read())
    S = lua.execute(open(os.path.join(ADDON, "Sources.lua"), encoding="utf-8").read() + "\nreturn HarvestChecklist.Sources")
    check(not S.HasGround(1) and S.Ground(1, 0, 0) is None and S.Reach(1, lua.table()) is None,
          "Sources answers without walking maps")
    # 10: another addon is named only by Sources.lua (comments stripped so docs/headers may explain the seam)
    strip_comments = re.compile(r"--\[(=*)\[.*?\]\1\]|--[^\n]*", re.S)
    for path in glob.glob(os.path.join(ADDON, "*.lua")):
        name = os.path.basename(path)
        if name != "Sources.lua":
            text = strip_comments.sub("", open(path, encoding="utf-8").read())
            for other in ("WowCompanion_Walk", "CompendiumEGLink", "CompendiumDropTables", "CompendiumBaseline", "CompendiumPlaces", "CompendiumProfessions", "WowCompanionItems",
                          "Polestar", "SimpleControllerKeyboard", "WC.Market", "WC.Trade", "WC.LootData",
                          "WC.Companion", "Harvest.", "HarvestDB", "HarvestCharacterDB"):
                check(other not in text, "%s names %s" % (name, other))
    for p in problems:
        print("FAIL", p)
    print("%d runs, seed %d: %s" % (runs, seed, "ok" if not problems else "%d problems" % len(problems)))
    sys.exit(1 if problems else 0)


def session(rnd, t, character, start, npcs, scope_holiday):
    """A UI session's records as Harvest makes them (lines Model.lua writes, values in the lines' own
    precision), from time t: a header, a walk, plate edges with lives and ranges, a disturbed stretch,
    sightings whose facts change over time, a life's GUID, the spell ranges, dialogs, offers and gossip,
    a kill, an instance and back, a holiday change, and a chunk's end mid-session."""
    head = dict(TRUSTED, time=t, schema=SCHEMA, character=character, instance="none", start=start, events={scope_holiday: 1})
    recs = [(t, head), (t, {"kind": "rungs", "rows": [{"spell": 339, "min": 0, "max": 30}, {"spell": 5185, "min": 8, "max": 25}]})]
    life = {}
    x, y = rnd.uniform(200, 800), rnd.uniform(200, 800)
    fight = False
    for i in range(rnd.randrange(150, 300)):
        t += rnd.choice([0, 0, 1, 1, 2])
        roll = rnd.random()
        if i == 120:
            recs.append((t, dict(head, time=t, start="chunk")))
        elif i == 60:
            recs.append((t, {"kind": "events", "events": {scope_holiday: 1, 341: 2}}))
        elif i in (80, 100):
            fight = i == 80
        elif roll < 0.28:
            x = min(990, max(10, x + rnd.uniform(-8, 8)))
            y = min(990, max(10, y + rnd.uniform(-8, 8)))
            recs.append((t, {"kind": "at", "map": 7, "x": round(x, 3), "y": round(y, 3)}))
        elif roll < 0.7:
            npc = rnd.choice(npcs)
            n = life.setdefault(npc, len(life) + 1)
            calm = dict(CALM, combat=True) if fight else CALM
            rng = {339: rnd.randrange(0, 2)} if rnd.random() < 0.7 else {}
            recs.append((t, dict(calm, kind="edge", edge=rnd.choice(["in", "near", "range", "hold", "out"]), npc=npc, life=n,
                                 near=rnd.randrange(0, 16), dead=False, loading=False, map=7, x=round(x, 3), y=round(y, 3),
                                 ms=t * 1000 + rnd.randrange(0, 999), range=rng, speed=rnd.choice([0, 0, 0, 7]))))
        elif roll < 0.78:
            recs.append((t, dict(CALM, kind="unit", via=rnd.choice(["target", "mouse", "soft"]), npc=rnd.choice(npcs),
                                 level=rnd.randrange(10, 14), reaction=rnd.randrange(2, 6), **{"class": rnd.choice(["normal", "elite"])},
                                 near=rnd.randrange(0, 16), map=7, x=round(x, 3), y=round(y, 3))))
        elif roll < 0.81:
            npc = rnd.choice(npcs)
            if npc in life:
                recs.append((t, {"kind": "life", "life": life[npc], "guid": "Creature-0-1-1-1-%d-%04X" % (npc, life[npc])}))
        elif roll < 0.85:
            recs.append((t, {"kind": "dialog", "src": "npc", "id": rnd.choice(npcs), "what": rnd.choice(["gossip", "quest", "vendor"]),
                             "map": 7, "x": round(x, 3), "y": round(y, 3)}))
        elif roll < 0.89:
            qs = rnd.sample([71, 72, 73, 74], rnd.randrange(0, 4))
            recs.append((t, {"kind": "offer", "src": "npc", "id": npcs[0], "window": rnd.choice(["gossip", "greeting", "detail"]),
                             "rows": [{"quest": q, "frequency": rnd.choice([0, 1]), "repeatable": rnd.random() < 0.5,
                                       "trivial": rnd.random() < 0.5} for q in qs], "map": 7, "x": round(x, 3), "y": round(y, 3)}))
        elif roll < 0.91:
            recs.append((t, {"kind": "gossip", "src": "npc", "id": npcs[1], "rows": [{"icon": rnd.choice([0, 1, 2, 3, 4])}]}))
        elif roll < 0.94:
            recs.append((t, {"kind": "kill", "k": i, "npc": rnd.choice(npcs), "group": 0, "map": 7, "x": round(x, 3), "y": round(y, 3)}))
        elif roll < 0.95:
            # an object opened (its spots, B.ObjectSpots), a node gathered (its kind)
            recs.append((t, {"kind": "dialog", "src": "object", "id": 900 + rnd.randrange(0, 3), "what": "open",
                             "map": 7, "x": round(x + rnd.uniform(-3, 3), 3), "y": round(y + rnd.uniform(-3, 3), 3)}))
        elif roll < 0.96:
            recs.append((t, {"kind": "loot", "window": rnd.choice(["herb", "mine", "open"]), "src": "object",
                             "id": 900 + rnd.randrange(0, 3), "k": i, "group": 0, "map": 7,
                             "x": round(x + rnd.uniform(-3, 3), 3), "y": round(y + rnd.uniform(-3, 3), 3)}))
        elif roll < 0.97:
            # a quest's objective ticked where it was done, and the map's quest areas
            recs.append((t, {"kind": "progress", "quest": 71, "objective": rnd.randrange(1, 3), "have": rnd.randrange(0, 8),
                             "need": 8, "map": 7, "x": round(x + rnd.uniform(-2, 2), 3), "y": round(y + rnd.uniform(-2, 2), 3)}))
        elif roll < 0.975:
            recs.append((t, {"kind": "questmap", "map": 7, "rows": [{"quest": q, "x": round(rnd.uniform(100, 900), 3),
                                                                     "y": round(rnd.uniform(100, 900), 3), "type": 0}
                                                                    for q in rnd.sample([71, 72, 73], 2)]}))
        elif roll < 0.985:
            recs.append((t, {"kind": "instance", "type": rnd.choice(["none", "none", "party"]), "id": 0}))
        else:
            recs.append((t, {"kind": "layer", "from": 1, "to": 2}))
    return recs, t


def live_read(rnd, run, check):
    """17: one path for both (CLAUDE.md): what a session folds live is what the journal's read folds of
    the same records next session, whatever order they arrive in. The journal holds a session of one
    character with a reload inside it (a second scope); the live session is a second character's, its
    records handed over while the journal is still read, in a random order among the read's frames.
    Against everything read back from chunks: the same places of every creature, the same walked and
    visited cells and points, and the same book (each "as last read" field the newest record's)."""
    npcs = [rnd.randrange(100, 140) for _ in range(6)]
    a, t = session(rnd, 1000, "c1", "login", npcs, 201)
    b, t = session(rnd, t + 5, "c1", "reload", npcs, 201)
    c, _ = session(rnd, t + 3600, "c2", "login", npcs, 202)
    x, y = fold_world(a + b, c, rnd), fold_world(a + b + c, [])
    for what, get in (("the walked cells", "return CANON(HarvestChecklist.Whole(7))"),
                      ("the visited cells and points", "local s = HarvestChecklist.Stores() return CANON({ s.visited, s.points })"),
                      ("the book", "return CANON(BOOK)")):
        fa, fb = x.loadstring(get)(), y.loadstring(get)()
        if fa != fb:
            i = next((k for k in range(min(len(fa), len(fb))) if fa[k] != fb[k]), min(len(fa), len(fb)))
            check(False, "17 run %d: %s folded live, in another order, differ from the same read back, at %r / %r"
                  % (run, what, fa[max(0, i - 100):i + 100], fb[max(0, i - 100):i + 100]))
            return
    for npc in sorted(set(npcs)):
        get = "local T = HarvestChecklist.Places return CANON(T.Places(HarvestChecklist.Facts(), 7, HarvestChecklist.Map(7), %d))" % npc
        pa, pb = x.loadstring(get)(), y.loadstring(get)()
        if pa != pb:
            i = next((k for k in range(min(len(pa), len(pb))) if pa[k] != pb[k]), min(len(pa), len(pb)))
            check(False, "17 run %d: creature %d placed live, in another order, differs from the same read back, at %r / %r"
                  % (run, npc, pa[max(0, i - 150):i + 100], pb[max(0, i - 150):i + 100]))


def inside(check):
    """14: what is recorded inside an instance (the header's or an instance line's type not
    "none") stands on no map's cells: a walk there sees nothing; one after leaving does."""
    lua = luagame.runtime()
    g = lua.globals()
    lua.execute("Harvest = {}")
    M = lua.execute(open(MODEL, encoding="utf-8").read())
    install_stage(lua)
    g.HarvestDB = lua.table_from({"seq": 0, "chunks": lua.table()})
    g.HarvestCharacterDB = lua.table_from({"id": "c1"})
    g.NOW = 1000
    # the one background budget (Core's Background.lua) the journal's read runs on
    lua.execute(open(BACKGROUND, encoding="utf-8").read())
    for name in ("Game.lua", "Grid.lua", "Sources.lua", "Records.lua", "Checkpoint.lua", "Checklist.lua"):
        lua.execute(open(os.path.join(ADDON, name), encoding="utf-8").read())
    Cl = g.HarvestChecklist
    Cl.Read()
    g.RUN()
    head = {"kind": "session", "time": 100, "schema": SCHEMA, "nameplateMaxDistance": "45", "nameplateShowFriendlyNpcs": "1",
            "nameplateShowEnemies": "1", "nameplateShowEnemyMinus": "1", "nameplateShowAll": "1", "nameplateShowOffscreen": "1",
            "instance": "party"}

    def whole():
        return len(plain(Cl.Whole(7)) or {})

    def walk(x, y):
        # a live point is held a second (Grid.lua's G.Path: a burst may follow it); the clock lets it go
        g.LIVE(to_lua(lua, {"kind": "at", "map": 7, "x": x, "y": y}))
        g.NOW = g.NOW + 2
        g.RUN()
    g.LIVE(to_lua(lua, head))
    walk(300, 300)
    check(whole() == 0, "14: a walk inside an instance saw %d cells" % whole())
    g.LIVE(to_lua(lua, {"kind": "instance", "type": "none", "id": 0}))
    walk(300, 300)
    check(whole() > 0, "14: a walk after leaving the instance saw nothing")
    g.LIVE(to_lua(lua, {"kind": "instance", "type": "pvp", "id": 30}))
    n = whole()
    walk(700, 700)
    check(whole() == n, "14: a walk in a battleground saw cells")


def stacked(rnd, run, check):
    """12: a stacked area of the zone (walking cells of two levels, LOW and LOW + 100 high), walked
    on random levels, half in the journal and half live (including during a suspended floor replay). Each
    state check 12 wants is made by a run of its own, never left to the draw: every fifth run the
    walking maps give no level's height ("unknown": drawn at random, ten runs missed it about one
    seed in nine), the next walks every walking cell of both levels ("answered": at the measured
    reach, 25.6 yd, a random walk of 40 points left none answered in six runs, seed 467968971),
    the next walks nothing ("open")."""
    lua = luagame.runtime()
    g = lua.globals()
    lua.execute("Harvest = {}")
    M = lua.execute(open(MODEL, encoding="utf-8").read())
    install_stage(lua)
    T, C = 1600 / 3, 64
    cs = T / C
    heights = run % 5 != 0
    e0, s0, side = rnd.uniform(100, 400), rnd.uniform(100, 400), rnd.uniform(20, 120)
    low = rnd.uniform(-30, 30)
    stack = {}  # walking cell (tile i, j, byte) -> its middle in map yards

    def ground(inst, x, y, reach=None, ms=None):
        i, j = math.floor(x / T), math.floor(y / T)
        x0, y0 = i * T, j * T
        spread, floors = bytearray(C * C), {}
        for a in range(C):
            for b in range(C):
                e, so = 5000 - (y0 + (b + 0.5) * cs), 5000 - (x0 + (a + 0.5) * cs)
                if e0 <= e <= e0 + side and s0 <= so <= s0 + side:
                    spread[a * C + b] = 100
                    floors[a * C + b + 1] = [low, low + 100]
                    stack[(i, j, a * C + b)] = (e, so)
        return (bytes([1]) * (C * C), x0, y0, cs, C, bytes(spread)) + ((to_lua(lua, floors),) if heights else ())

    points = []
    if heights and run % 5 == 1:
        # every walking cell of both levels walked over: each patch is seen, the cells answered
        steps = int(side / cs) + 2
        for a in range(steps):
            for b in range(steps):
                e, so = e0 + a * cs, s0 + b * cs
                for z in (low, low + 100):
                    points.append({"kind": "at", "map": 7, "x": round(e / 600 * 1000), "y": round(so / 600 * 1000),
                                   "z": round(z, 1), "ze": 0})
    elif not (heights and run % 5 == 2):
        for _ in range(rnd.randint(0, 40)):
            e, so = e0 + rnd.uniform(-30, side + 30), s0 + rnd.uniform(-30, side + 30)
            z = rnd.choice([low, low + 100, low + 50]) + rnd.uniform(-20, 20)
            points.append({"kind": "at", "map": 7, "x": round(e / 600 * 1000), "y": round(so / 600 * 1000),
                           "z": round(z, 1), "ze": rnd.choice([0, 0.02, 2])})
    old, live = points[:len(points) // 2], points[len(points) // 2:]
    head = {"kind": "session", "time": 100, "schema": SCHEMA, "nameplateMaxDistance": "45", "nameplateShowFriendlyNpcs": "1",
            "nameplateShowEnemies": "1", "nameplateShowEnemyMinus": "1", "nameplateShowAll": "1", "nameplateShowOffscreen": "1"}
    chunk = "\n".join([M.Line(to_lua(lua, head), 0)] + [M.Line(to_lua(lua, r), i + 1) for i, r in enumerate(old)])
    g.HarvestDB = lua.table_from({"seq": 1, "chunks": lua.table_from({1: chunk})})
    g.HarvestCharacterDB = lua.table_from({"id": "c1"})
    g.NOW = 1000
    # the one background budget (Core's Background.lua) the journal's read runs on
    lua.execute(open(BACKGROUND, encoding="utf-8").read())
    for name in ("Game.lua", "Grid.lua", "Sources.lua", "Records.lua", "Checkpoint.lua", "Checklist.lua"):
        lua.execute(open(os.path.join(ADDON, name), encoding="utf-8").read())
    # the walking maps' stand-in in Sources.lua's place (their reader is crates/wc-nav/tests/walkmaps.rs's)
    lua.execute("""return function(ground) local S = HarvestChecklist.Sources
        S.HasGround = function() return true end
        S.Ground = function(...) return ground(...) end
        S.Reach = function() return { got = {}, Step = function() return true end } end end""")(ground)
    Cl = g.HarvestChecklist
    Cl.Read()
    g.RUN()
    if run % 5 == 1:
        # Force a deadline inside private floor replay; send live observations before
        # it resumes. Totals and last-seen timestamps below must still match the oracle.
        lua.execute("""local grid=HarvestChecklist.Grid;local lift=grid.Lifted;local extra=0;local base=debugprofilestop
            debugprofilestop=function() return base()+extra end
            grid.Lifted=function(...) if not HIT then HIT=true;extra=4 end;return lift(...) end""")
    if run == 0:
        # Failed reach must stop before enumerating tiles. Retry with a new handle after recovery.
        src=Cl.Sources; good=src.Reach;src.Reach=lua.eval("function() return {got={},Step=function() return nil end} end")
        tiles = Cl.Grid.Tiles
        Cl.Grid.Tiles = lua.eval('function() error("enumerated tiles without reach") end')
        Cl.Walk(7);g.RUN()
        check(Cl.LoadLog.terrain.partial and not list(Cl.Off(7).keys()), "unknown reach published terrain")
        Cl.Grid.Tiles = tiles
        src.Reach=good
        # One unreadable tile masks *all* overlapping cells, even shared edges painted by its neighbor.
        normal = src.Ground
        def missing(inst, x, y, *unused):
            i,j = math.floor(x/T),math.floor(y/T)
            return None if i == j == 9 else (bytes([3]),i*T,j*T,T,1,bytes([0]))
        src.Ground = missing
        Cl.Walk(9); g.RUN()
        m, cell = Cl.Map(9), Cl.Grid.CELL
        expected = {c for c in range(int(m.cols*m.rows)) if (c % m.cols)*cell >= 5000-9*T
                    or (c // m.cols)*cell >= 5000-9*T}
        assert Cl.LoadLog.terrain.partial and dict(Cl.Off(9).items()) == dict.fromkeys(expected,"unreachable")
        src.Ground = normal
    Cl.Walk(7)
    if run % 5 == 1:
        g.RUN(lua.eval("function() return HIT end"))
        assert g.HIT and Cl.LoadLog.terrain is None, "floor replay was not interrupted"
        assert all(Cl.Level(7, cell) is None for cell in range(int(Cl.Map(7).cols * Cl.Map(7).rows)))
    else:
        g.RUN()
    # the live session's own header (as Harvest writes at login): until one, its schema is unknown
    g.LIVE(to_lua(lua, head))
    for i, r in enumerate(live):
        g.NOW = 2000 + i
        g.LIVE(to_lua(lua, r))
    g.NOW = 2000 + len(live) + 2
    g.RUN()
    timing = Cl.LoadLog.terrain
    check(not timing.partial and timing.waitMS >= 0 and timing.workMS >= timing.maxMS >= timing.peakMS > 0
          and timing.peakPhase, "terrain time/phase attribution invalid")
    G, m = Cl.Grid, Cl.Map(7)
    cols = int(m.cols)
    reach = G.REACH
    # each stacked cell's patches, and when each was first seen (by an independent statement of
    # Lifted: within reach of every place the point may stand for)
    cells = {}
    for (i, j, byte), (e, so) in stack.items():
        for row in range(int(m.rows)):
            for col in range(cols):
                if (col * G.CELL < e + cs / 2 and e - cs / 2 < min((col + 1) * G.CELL, 600)
                        and row * G.CELL < so + cs / 2 and so - cs / 2 < min((row + 1) * G.CELL, 600)):
                    for z in (low, low + 100):
                        seen = None
                        for k, r in enumerate(points):
                            d = math.sqrt((r["x"] * 0.6 - e) ** 2 + (r["y"] * 0.6 - so) ** 2 + (r["z"] - z) ** 2)
                            if d + math.sqrt(2 * 600 ** 2) / 2000 + cs / math.sqrt(2) + r["ze"] + 0.05 <= reach:
                                seen = 101 + k if k < len(old) else 2000 + k - len(old)
                                break
                        cells.setdefault(row * cols + col, []).append(seen)
    states = set()
    for cell in range(cols * int(m.rows)):
        got = plain(Cl.Level(7, cell))
        if got is not None:
            states.add("unknown" if not got else "answered" if got.get("when") else "open")
        want = cells.get(cell)
        if want is None:
            check(got is None, "run %d: cell %d not stacked has levels %s" % (run, cell, got))
        elif not heights:
            check(got == [] or got == {}, "run %d: cell %d with no heights given has %s" % (run, cell, got))
        else:
            left = sum(1 for t in want if t is None)
            when = None if left else max(want)
            check(got == {"total": len(want), "left": left, **({"when": when} if when else {})},
                  "run %d: cell %d's levels %s, want %d patches, %d unseen, all by %s" % (run, cell, got, len(want), left, when))
    made = {0: "unknown", 1: "answered", 2: "open"}.get(run % 5)
    if made:
        check(made in states, "run %d: made to show %s, the stacked cells drawn were %s" % (run, made, sorted(states)))
    return states


# a Lua value as text, keys sorted: equal values, equal text
DUMP = """function(v)
	local function dump(v)
		if type(v) ~= "table" then return tostring(v) end
		local keys = {}
		for k in pairs(v) do keys[#keys + 1] = k end
		table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
		local out = {}
		for _, k in ipairs(keys) do out[#out + 1] = tostring(k) .. "=" .. dump(v[k]) end
		return "{" .. table.concat(out, ",") .. "}"
	end
	return dump(v)
end"""


def check_flags(lua, M, Rec, check):
    """3: every boolean (Model.lua's FLAGS), a field or a row's value, read back as the true or false
    it was written, false never a "0" (a true value in Lua)"""
    flags = set(plain(M.Schema.FLAGS))
    for kind, fields in plain(M.Schema.FIELDS).items():
        fields = list(fields.values()) if isinstance(fields, dict) else fields
        rows = plain(M.Schema.ROWS[kind]) if M.Schema.ROWS[kind] else []
        rows = list(rows.values()) if isinstance(rows, dict) else rows
        cases = [(f, None) for f in fields if f in flags] + [("rows", r) for r in rows if r in flags]
        for field, row in cases:
            for v in (False, True):
                rec = {"kind": kind}
                if row:
                    rec["rows"] = [{rows[0]: 1, row: v}]
                else:
                    rec[field] = v
                got = []
                Rec.Read(M.Line(to_lua(lua, {"kind": "session", "time": 1, "schema": SCHEMA}), 0) + "\n" + M.Line(to_lua(lua, rec), 1),
                         lambda r, t: got.append(plain(r)))
                said = got[-1]["rows"][0].get(row) if row else got[-1].get(field)
                check(said is v, "3: %s's %s written %s read back %r" % (kind, row or field, v, said))


def smallest(points):
    """The smallest circle (x, y, r) holding the points (Welzl's, iterative)."""
    def two(a, b):
        x, y = (a[0] + b[0]) / 2, (a[1] + b[1]) / 2
        return x, y, math.hypot(a[0] - x, a[1] - y)

    def three(a, b, c):
        d = 2 * (a[0] * (b[1] - c[1]) + b[0] * (c[1] - a[1]) + c[0] * (a[1] - b[1]))
        if d == 0:
            return max((two(a, b), two(a, c), two(b, c)), key=lambda t: t[2])
        a2, b2, c2 = a[0] ** 2 + a[1] ** 2, b[0] ** 2 + b[1] ** 2, c[0] ** 2 + c[1] ** 2
        x = (a2 * (b[1] - c[1]) + b2 * (c[1] - a[1]) + c2 * (a[1] - b[1])) / d
        y = (a2 * (c[0] - b[0]) + b2 * (a[0] - c[0]) + c2 * (b[0] - a[0])) / d
        return x, y, math.hypot(a[0] - x, a[1] - y)

    def out(c, p):
        return math.hypot(p[0] - c[0], p[1] - c[1]) > c[2] + 1e-9

    def cross(o, a, b):
        return (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0])
    # the circle round the points is the circle round their hull's corners (fewer, so fast)
    pts, hull = sorted(set(points)), []
    for seq in (pts, pts[::-1]):
        part = []
        for p in seq:
            while len(part) >= 2 and cross(part[-2], part[-1], p) <= 0:
                part.pop()
            part.append(p)
        hull += part[:-1]
    points = hull or pts
    c = (points[0][0], points[0][1], 0.0)
    for i, p in enumerate(points):
        if out(c, p):
            c = (p[0], p[1], 0.0)
            for j in range(i):
                if out(c, points[j]):
                    c = two(p, points[j])
                    for k in range(j):
                        if out(c, points[k]):
                            c = three(p, points[j], points[k])
    return c


# Region's circle is the smallest round its extent in 8 directions. Each side stops at a square
# of STEP or less that no bound rules out alone, so each lies within SLACK (a STEP square's
# diagonal) of meeting every bound singly: the circle is no wider than the smallest round the
# points meeting the bounds each eased by SLACK, by the 8 sides' 1 / cos(pi / 8)
SLACK = 0.5 * math.sqrt(2)
WIDER = 1 / math.cos(math.pi / 8)


def eased(cons):
    return [(x, y, max(0.0, lo - SLACK), hi + SLACK) for x, y, lo, hi in cons]


def shapes(lua, G, lcons, cons, reg, allowed, inside, rnd, check, run):
    """13: a place's true shape, against its bounds."""
    s = G.Shape(lcons, reg.x, reg.y, reg.r + G.SHAPE)
    if s is None:
        check(not allowed, "13 run %d: no shape, yet %s is allowed" % (run, allowed[:1]))
        return
    S = s.step
    for x, y in allowed:
        check(G.InShape(s, x, y), "13 run %d: the shape loses the allowed point %s" % (run, (x, y)))
    sq, half = [], S * math.sqrt(2) / 2
    for j in range(s.j0, s.j1 + 1):
        row = s.rows[j]
        r = list(row.values()) if row else []
        for k in range(0, len(r), 2):
            for i in range(r[k], r[k + 1] + 1):
                sq.append((i, j))
                mx, my = (i + 0.5) * S, (j + 0.5) * S
                ruled = any(math.hypot(mx - cx, my - cy) - half > hi or math.hypot(mx - cx, my - cy) + half < lo
                            for cx, cy, lo, hi in cons)
                check(not ruled, "13 run %d: the shape holds square %s, which a bound rules out" % (run, (i, j)))
    check(len(sq) == s.n, "13 run %d: the shape counts %d squares, holds %d" % (run, s.n, len(sq)))
    have = set(sq)
    # InShape, ShapeNear and ShapeFar by its squares
    for _ in range(50):
        x, y = reg.x + rnd.uniform(-reg.r - 10, reg.r + 10), reg.y + rnd.uniform(-reg.r - 10, reg.r + 10)
        sq_in = (math.floor(x / S), math.floor(y / S)) in have
        check(bool(G.InShape(s, x, y)) == sq_in, "13 run %d: InShape %s at %s" % (run, not sq_in, (x, y)))
        near, nx, ny = G.ShapeNear(s, x, y)
        want = min(math.hypot(max(i * S - x, 0, x - (i + 1) * S), max(j * S - y, 0, y - (j + 1) * S)) for i, j in sq)
        check(abs(near - want) < 1e-6, "13 run %d: ShapeNear %.3f, want %.3f" % (run, near, want))
        far = G.ShapeFar(s, x, y)
        want = max(math.hypot(max(abs(x - i * S), abs(x - (i + 1) * S)), max(abs(y - j * S), abs(y - (j + 1) * S))) for i, j in sq)
        check(abs(far - want) < 1e-6, "13 run %d: ShapeFar %.3f, want %.3f" % (run, far, want))
        check(abs(math.hypot(nx - x, ny - y) - near) < 1e-6, "13 run %d: ShapeNear's point is not at its distance" % run)
    # the outline runs round the edge, never through a square of the shape (the player, 2026-12-04:
    # the inside and the heat spilled past an edge drawn through the edge squares): each point near
    # the shape and in none of its squares, each square's corners inside the lines (even-odd), so
    # no line crosses a square; and G.Fill's trapezoids hold exactly what the lines hold
    lines = [list(line.values()) for line in G.Outline(s).values()]

    def inside(x, y):
        n = False
        for pts in lines:
            m = len(pts) // 2
            for q in range(m):
                ax, ay, bx, by = pts[2 * q], pts[2 * q + 1], pts[2 * ((q + 1) % m)], pts[2 * ((q + 1) % m) + 1]
                if (ay > y) != (by > y) and x < ax + (bx - ax) * (y - ay) / (by - ay):
                    n = not n
        return n
    for pts in lines:
        check(len(pts) >= 6, "13 run %d: an outline of %d points" % (run, len(pts) // 2))
        for q in range(0, len(pts), 2):
            x, y = pts[q], pts[q + 1]
            check(G.ShapeNear(s, x, y)[0] <= S, "13 run %d: an outline point %s off the shape" % (run, (x, y)))
            fx, fy = x / S, y / S
            check(not ((math.floor(fx), math.floor(fy)) in have and fx % 1 > 1e-9 and fy % 1 > 1e-9),
                  "13 run %d: an outline point %s inside a square of the shape" % (run, (x, y)))
    for i, j in sq[:600]:
        e = 1e-6
        for cx, cy in ((i + e, j + e), (i + 1 - e, j + e), (i + e, j + 1 - e), (i + 1 - e, j + 1 - e), (i + 0.5, j + 0.5)):
            if not inside(cx * S, cy * S):
                check(False, "13 run %d: the edge cuts square %s near %s" % (run, (i, j), (cx, cy)))
                break
    traps = [list(t.values()) for t in G.Fill(s).values()]
    for y0, y1, a0, a1, b0, b1 in traps:
        check(y0 < y1 and a0 <= b0 + 1e-9 and a1 <= b1 + 1e-9, "13 run %d: a bad trapezoid %s" % (run, (y0, y1, a0, a1, b0, b1)))

    def filled(x, y):
        for y0, y1, a0, a1, b0, b1 in traps:
            if y0 <= y < y1:
                f = (y - y0) / (y1 - y0)
                if a0 + (a1 - a0) * f <= x < b0 + (b1 - b0) * f:
                    return True
        return False
    for _ in range(200):
        x, y = reg.x + rnd.uniform(-reg.r - 10, reg.r + 10), reg.y + rnd.uniform(-reg.r - 10, reg.r + 10)
        check(filled(x, y) == inside(x, y), "13 run %d: the fill %s the lines at %s" % (
            run, "past" if filled(x, y) else "short of", (x, y)))
    # Heat: how many shapes hold a square (G.Union's count); ShapeWithin: containment of squares
    box = G.BoxShape(reg.x - reg.r / 2, reg.y - reg.r / 2, reg.x + reg.r / 2, reg.y + reg.r / 2)
    heat = G.Heat(lua.table_from([s, box, s]))
    hb = set()
    for j in range(box.j0, box.j1 + 1):
        r = list(box.rows[j].values())
        for i in range(r[0], r[1] + 1):
            hb.add((i, j))
    for c in list(have | hb)[:400]:
        want = 2 * (c in have) + (c in hb)
        row = heat.rows[c[1]]
        r = list(row.values()) if row else []
        got = next((r[k + 2] for k in range(0, len(r), 3) if r[k] <= c[0] <= r[k + 1]), 0)
        check(got == want, "13 run %d: heat %d at %s, want %d" % (run, got, c, want))
    check(bool(G.ShapeWithin(s, s)), "13 run %d: a shape not within itself" % run)
    check(bool(G.ShapeWithin(box, s)) == hb.issubset(have), "13 run %d: ShapeWithin wrong" % run)


def held(lua, T, check, f, m, movers):
    """The walking maps held (a fight: every tile "ask again", forever): the tiers wait, a yield at a
    time, and never spin inside one frame; unpaced they are refused (the reload of 2026-12-05 hung the
    game after its journal was read: a loop asking the ground again with no frame between is one)."""
    probe = lua.eval("""function(T, f, m, movers)
        local asked = 0
        T.Floor(function() asked = asked + 1 return nil end)
        local co = coroutine.create(function() return T.Tiers(f, 7, m, 9, movers, coroutine.yield) end)
        local resumes, most, before = 0, 0, 0
        while coroutine.status(co) == "suspended" and asked < 50 and resumes < 1000000 do
            assert(coroutine.resume(co))
            resumes = resumes + 1
            most, before = math.max(most, asked - before), asked
        end
        -- unpaced: refused at once, before any ground is asked (an unpaced ask with the ground held
        -- never returned)
        local unpaced = pcall(T.Tiers, f, 7, m, 9, movers)
        T.Floor(nil)
        return coroutine.status(co), asked, most, unpaced
    end""")
    status, asked, most, unpaced = probe(T, f, m, movers)
    check(status == "suspended" and asked > 0, "13: the ground held, the tiers %s after %d asks (never ending nor waiting)" % (status, asked))
    check(most <= 1, "13: the ground held, %d asks within one frame (each must wait for the next)" % most)
    check(not unpaced, "13: the tiers made with no pace (the walking maps asked with no frame between)")


def regions(lua, G, T, rnd, check):
    """13: Region against bounds every point of a random set allows or none does, and a
    creature's place from its edges (Harvest's Edges.lua) as T.Add and T.Places make it."""
    def cons_lua(cons):
        return lua.table_from([lua.table_from({"x": x, "y": y, "lo": lo, "hi": hi}) for x, y, lo, hi in cons])

    def inside(cons, x, y):
        return all(lo <= math.hypot(x - cx, y - cy) <= hi for cx, cy, lo, hi in cons)
    for run in range(60):
        tx, ty = rnd.uniform(0, 100), rnd.uniform(0, 100)
        cons = []
        for _ in range(rnd.randint(1, 6)):
            px, py = rnd.uniform(-50, 150), rnd.uniform(-50, 150)
            d = math.hypot(tx - px, ty - py)
            kind = rnd.choice(["disc", "past", "ring"])
            lo = max(0.0, d - rnd.uniform(0, 4)) if kind != "disc" else 0.0
            hi = d + rnd.uniform(0, 4) if kind != "past" else math.inf
            cons.append((px, py, lo, hi))
        cons.append((tx + rnd.uniform(-30, 30), ty + rnd.uniform(-30, 30), 0.0, 60.0))
        cons[-1] = cons[-1][:3] + (max(60.0, math.hypot(tx - cons[-1][0], ty - cons[-1][1]) + 1),)
        if rnd.random() < 0.3:
            # a bound the point breaks: allowed or not, as sampled
            cons.append((tx, ty, 70.0, 80.0))
        reg = G.Region(cons_lua(cons))
        tight = min(cons, key=lambda c: c[3])
        allowed = [(x, y) for x, y in ((tight[0] + rnd.uniform(-tight[3], tight[3]), tight[1] + rnd.uniform(-tight[3], tight[3]))
                                       for _ in range(3000)) if inside(cons, x, y)]
        if inside(cons, tx, ty):
            allowed.append((tx, ty))
        if reg is None:
            check(not allowed, "13 run %d: Region says no point fits, yet %s does" % (run, allowed[:1]))
            continue
        rx, ry, rr = reg.x, reg.y, reg.r
        for x, y in allowed:
            if not math.hypot(x - rx, y - ry) <= rr + 1e-6:
                check(False, "13 run %d: Region (%.2f, %.2f, r %.2f) loses %s" % (run, rx, ry, rr, (x, y)))
        shapes(lua, G, cons_lua(cons), cons, reg, allowed, inside, rnd, check, run)
        # and no wider than the place needs: against the smallest circle round a grid of the
        # allowed points (g apart, so that circle is short of the true one by under g)
        if reg.r <= 15:
            g = reg.r / 25
            grid = [(reg.x + i * g, reg.y + j * g) for i in range(-26, 27) for j in range(-26, 27)]
            ease = eased(cons)
            fit = [p for p in grid if inside(ease, p[0], p[1])]
            if fit:
                need = smallest(fit)[2]
                check(reg.r <= (need + g) * WIDER + 1e-6,
                      "13 run %d: Region r %.2f, the place needs only %.2f" % (run, reg.r, need))
    # a creature's edges, from its truth: near bits at the bands' middles, a spell's range at
    # its maximum plus the middle of T.RANGE, a plate within the reach
    m = G.Map(1000, 1000)
    mid = [(a + b) / 2 for a, b in ((c[1], c[2]) for c in T.NEAR.values())]
    off = (T.RANGE[1] + T.RANGE[2]) / 2
    for run in range(20):
        moves = run % 4 == 3
        f = T.Facts()
        T.Add(f, lua.table_from(TRUSTED), 1, "s", 45)
        T.Add(f, lua.table_from({"kind": "rungs", "rows": lua.table_from([lua.table_from({"spell": 339, "min": 0, "max": 30}),
                                                                         lua.table_from({"spell": 5185, "min": 8, "max": 25})])}),
              1, "s", 45)
        T.Add(f, lua.table_from({"kind": "kill", "k": 1, "npc": 9, "group": 0, "map": 7, "x": 500, "y": 500}), 1, "s", 45)
        tx, ty = rnd.uniform(400, 600), rnd.uniform(400, 600)
        for i in range(40):
            if moves and i == 20:
                tx += 80
            a, d = rnd.uniform(0, 2 * math.pi), rnd.uniform(3, 44)
            px, py = tx + d * math.cos(a), ty + d * math.sin(a)
            near = sum(1 << j for j in range(4) if d <= mid[j])
            rng = {339: 1 if d <= 30 + off else 0}
            if 8 + off <= d <= 25 + off:
                rng[5185] = 1
            rec = dict(CALM, kind="edge", edge=rnd.choice(["in", "near", "range"]), npc=9, life=1, near=near, dead=False,
                       loading=False, map=7, x=px / m.w * 1000, y=py / m.h * 1000, ms=i, speed=4 if moves and i in (19, 20) else 0, range=lua.table_from(rng))
            T.Add(f, lua.table_from(rec), 2 + i, "s", 45)
        p = T.Places(f, 7, m, 9)
        spots = list(p.spots.values())
        areas = list(p.areas.values())
        moved = p.moved
        if moves:
            # one that moved is never a spot or an area: where it may be is the tiers' (T.Tiers;
            # their recall is the simulator's, tools/sim_places.py)
            check(moved, "13 life %d: a creature that moved is not called moved" % run)
            check(not spots and not areas, "13 life %d: one that moved is %d spots, %d areas" % (run, len(spots), len(areas)))
            check(p.movers and len(p.movers) == 1, "13 life %d: its life that moved not handed over for T.Tiers" % run)
            tiers = T.Tiers(f, 7, m, 9, p.movers, lua.eval("function() end"))  # no frame to yield to here
            check(not tiers or not tiers.sure or tiers.weak, "13 life %d: Sure ground outside Weakly's" % run)
            if run == 3 and tiers and tiers.weak:
                held(lua, T, check, f, m, p.movers)
            # made again after a new sighting (T.Tiers' memo: only the stretches whose sightings changed
            # worked out again), the same as made afresh with no memo
            a = rnd.uniform(0, 2 * math.pi)
            rec = dict(CALM, kind="edge", edge="near", npc=9, life=1, near=15, dead=False, loading=False, map=7,
                       x=(tx + 5 * math.cos(a)) / m.w * 1000, y=(ty + 5 * math.sin(a)) / m.h * 1000, ms=40)
            T.Add(f, lua.table_from(rec), 42, "s", 45)
            p = T.Places(f, 7, m, 9)
            if p.movers:
                nop = lua.eval("function() end")
                again = T.Tiers(f, 7, m, 9, p.movers, nop)
                uncached = lua.table_from(f)
                fresh = T.Tiers(uncached, 7, m, 9, p.movers, nop)
                same = lua.eval("""function(a, b)
                    local function rows(s)
                        if not s then return "" end
                        local o = {}
                        for j = s.j0, s.j1 do o[#o + 1] = j .. ":" .. table.concat(s.rows[j] or {}, ",") end
                        return table.concat(o, ";")
                    end
                    if not a or not b then return a == b end
                    return rows(a.sure) == rows(b.sure) and rows(a.weak) == rows(b.weak)
                end""")
                check(same(again, fresh), "13 life %d: the tiers made again from the memo differ from those made afresh" % run)
                # and from the runs an earlier session kept (T.Tiers' known), sound or stale
                if again and again.runs:
                    kept = T.Tiers(lua.table_from(f), 7, m, 9, p.movers, nop, None, again.runs)
                    check(same(kept, fresh), "13 life %d: the tiers made from kept runs differ from those made afresh" % run)
                    stale = lua.eval("""function(runs)
                        local o = {}
                        for life, stretches in pairs(runs) do
                            o[life] = {}
                            for sk, r in pairs(stretches) do o[life][sk] = { n = r.n - 1, v = r.v, cells = {}, ends = {}, sure = {}, sights = 0 } end
                        end
                        return o
                    end""")(again.runs)
                    kept = T.Tiers(lua.table_from(f), 7, m, 9, p.movers, nop, None, stale)
                    check(same(kept, fresh), "13 life %d: the tiers made from stale kept runs differ from those made afresh" % run)
            continue
        check(not moved, "13 life %d: a creature that stood still is called moved" % run)
        check(len(spots) == 1 and not areas, "13 life %d: one that stood still is %d spots and %d areas, not one spot" % (run, len(spots), len(areas)))
        for t in spots:
            check(math.hypot(t.x - tx, t.y - ty) <= t.r + 1e-6,
                  "13 life %d: placed within %.1f yd of (%.1f, %.1f), it stood %.1f off" % (run, t.r, t.x, t.y, math.hypot(t.x - tx, t.y - ty)))
            # and no wider than its edges allow: the smallest circle round the points every bound
            # allows (eased as Region's search is), a 0.25 yd grid of them (a fixed width here
            # failed where 40 edges left a place 10 yd across, seed 1292)
            cons = [(b.x / 1000 * m.w, b.y / 1000 * m.h, b.lo, b.hi) for page in f.lives.values() for l in page.values() for b in l.bounds.values()]
            ease = eased(cons)
            g = 0.25
            fit = [(t.x + i * g, t.y + j * g) for i in range(-int(t.r / g) - 2, int(t.r / g) + 3)
                   for j in range(-int(t.r / g) - 2, int(t.r / g) + 3) if inside(ease, t.x + i * g, t.y + j * g)]
            need = smallest(fit)[2] if fit else 0
            check(t.r <= (need + g) * WIDER + 1e-6, "13 life %d: placed within %.1f yd, its edges need only %.1f" % (run, t.r, need))
    # one GUID across reloads is one life: a life numbered in two UI sessions, a life line naming
    # the same GUID in each, is placed by both sessions' edges together; without the life lines,
    # each session's alone (two places, each wider)
    for run in range(10):
        tx, ty = rnd.uniform(400, 600), rnd.uniform(400, 600)
        out = []
        for named in (True, False):
            f = T.Facts()
            for s, scope in enumerate(("a", "b")):
                T.Add(f, lua.table_from(TRUSTED), 10 * s, scope, 45)
                if named:
                    T.Add(f, lua.table_from({"kind": "life", "life": 1, "npc": 9, "guid": "Creature-0-1-1-1-9-00000000AA"}),
                          10 * s, scope, 45)
                for i in range(6):
                    a = rnd.uniform(0, 2 * math.pi) if s == 0 else rnd.uniform(math.pi, 2 * math.pi)
                    d = rnd.uniform(3, 25)
                    px, py = tx + d * math.cos(a), ty + d * math.sin(a)
                    near = sum(1 << j for j in range(4) if d <= mid[j])
                    rec = dict(CALM, kind="edge", edge="near", npc=9, life=1, near=near, dead=False, loading=False,
                               map=7, x=px / m.w * 1000, y=py / m.h * 1000, ms=i)
                    T.Add(f, lua.table_from(rec), 10 * s + 1 + i, scope, 45)
            T.Add(f, lua.table_from({"kind": "kill", "k": 1, "npc": 9, "group": 0, "map": 7, "x": 500, "y": 500}), 30, "b", 45)
            out.append(f.lifeAt[9].n)
        check(out == [1, 2], "13 GUID %d: lives of one GUID in two UI sessions: %s (named, unnamed), not 1 and 2" % (run, out))


def known_regions(lua, G, T, rnd, check):
    """A solve given each life's kept region (T.Places' known) answers as one made afresh, and so does one
    given kept regions whose counts are stale (the lives gained bounds since): stale entries are solved
    again, never read."""
    m = G.Map(1000, 1000)
    same = lua.eval("""function(a, b)
        local function shape(s)
            if not s then return "-" end
            local o = {}
            for j = s.j0, s.j1 do o[#o + 1] = j .. ":" .. table.concat(s.rows[j] or {}, ",") end
            return table.concat(o, ";")
        end
        local function text(p)
            local o = { tostring(p.moved), tostring(p.conflict), tostring(p.measured_motion) }
            for _, s in ipairs(p.spots) do o[#o + 1] = ("%.6f,%.6f,%.6f"):format(s.x, s.y, s.r) end
            for _, a in ipairs(p.areas) do o[#o + 1] = shape(a.shape) end
            return table.concat(o, "|")
        end
        return text(a) == text(b), text(a), text(b)
    end""")
    stale = lua.eval("""function(r)
        local o = {}
        for k, v in pairs(r) do o[k] = { n = v.n - 1, x = 0, y = 0, r = 1, shape = false, uncertain = false } end
        return o
    end""")
    for run in range(6):
        recs = [(dict(TRUSTED), 1)]
        t = 2
        for life in range(1, 5):
            tx, ty = rnd.uniform(300, 700), rnd.uniform(300, 700)
            for i in range(6):
                a, d = rnd.uniform(0, 2 * math.pi), rnd.uniform(0, 4)
                x, y = tx + d * math.cos(a), ty + d * math.sin(a)
                if life == 4 and i == 3:
                    x, y = x + 150, y + 150  # a life whose bounds hold nowhere at once: its ground only
                speed = 4 if life == 3 and i == 2 else 0  # one measured speed: its ground, not a place
                recs.append((dict(CALM, kind="edge", edge="near", npc=9, life=life, near=15, dead=False, loading=False,
                                  map=7, x=x / m.w * 1000, y=y / m.h * 1000, ms=t, speed=speed), t))
                t += 1

        def fold():
            f = T.Facts()
            for rec, at in recs:
                T.Add(f, lua.table_from(rec), at, "s", 45)
            return f
        fresh = T.Places(fold(), 7, m, 9)
        kept = fresh.regions
        check(len(list(fresh.areas.values())) > 0 and any(v.uncertain for v in kept.values()),
              "13 known %d: the fixture makes no uncertain ground" % run)
        for label, known in (("kept", kept), ("stale", stale(kept))):
            ok, want, got = same(fresh, T.Places(fold(), 7, m, 9, None, known))
            check(ok, "13 known %d: a solve given %s regions differs from a fresh one:\n%s\n%s" % (run, label, want, got))


def absences(lua, G, T, rnd, check):
    """15: a plate missing where the player walked rules nothing out (measured: a creature standing
    within 25.6 yd of the player had no plate 13% of the time in Orgrimmar and 53% in Booty Bay), so
    walking round a creature on foot never changes its place; its sightings still place it."""
    m = G.Map(1000, 1000)
    plates = {"nameplateShowFriendlyNpcs": "1", "nameplateShowEnemies": "1", "nameplateShowEnemyMinus": "1",
              "nameplateShowAll": "1", "nameplateShowOffscreen": "1", "nameplateMaxDistance": "45"}

    def things(p):
        return list(p.spots.values()) + list(p.areas.values())

    def squares(p):
        return sum(T.Shape(x).n for x in things(p) if T.Shape(x))

    def holds(p, x, y):
        return any(T.Shape(a) and G.InShape(T.Shape(a), x, y) for a in things(p))

    def world(seed, tx, ty, kind, foot=True, burst=False, window=False, peace=None, roam=False, pinned=False,
              pulled=False, targeting=False, glimpse=False):
        r = random.Random(seed)
        f = T.Facts()
        ms = [0]

        def add(rec):
            T.Add(f, lua.table_from(rec), 1, "s", 45)

        def edge(e, x, y, near=0, life=1, npc=9, at_ms=None, calm=None):
            # targeting: out of a fight with a target all along (the orphans', 2026-12-04): still calm
            calm = calm or (dict(CALM, target=True) if targeting else CALM)
            ms[0] = at_ms if at_ms is not None else ms[0] + 1000
            add(dict(calm, kind="edge", edge=e, npc=npc, life=life, near=near, dead=False, loading=False,
                     map=7, x=x, y=y, ms=ms[0]))

        def at(x, y):
            # not on foot (foot False: flying), the path reads no absence: the world uncut
            rec = {"kind": "at", "map": 7, "x": x, "y": y}
            if not foot:
                rec["as"] = "fly"
            add(rec)

        def ring(lo, hi):
            a, d = r.uniform(0, 2 * math.pi), r.uniform(lo, hi)
            return tx + d * math.cos(a), ty + d * math.sin(a)
        head = {"kind": "session", "schema": 17, "time": 1, "start": "login"}
        head.update(plates)
        add(head)
        if peace is not None:
            add({"kind": "unit", "via": "target", "npc": 9, "map": 7, "x": tx, "y": ty + 5, "attack": not peace})
        # first seen from the east: a plate within reach, past every interaction distance (or, pinned,
        # within them all from right by it)
        x, y = (tx + 5, ty) if pinned else (tx + r.uniform(32, 40), ty + r.uniform(-5, 5))
        at(x, y)
        edge("in", x, y, near=15 if pinned else 0)
        if window:
            add({"kind": "dialog", "what": "gossip", "src": "npc", "id": 9, "life": 1, "map": 7, "x": tx + 2, "y": ty})
        if glimpse:
            # targeted by the player once its plate had shown (schema 20: the unit line names its life),
            # within every interaction distance: a bound on its life, never a sighting of its own
            add(dict(CALM, kind="unit", via="target", npc=9, life=1, map=7, x=tx + 3, y=ty, near=15, attack=False))
        if roam:
            edge("near", tx + 200, ty, near=15)  # seen again 200 yd off: it moved
        ox, oy = tx + 38, ty  # its plate going at a distance
        at(ox, oy)
        edge("out", ox, oy)
        # walked round it past the plates' reach: no plate (pinned: one point right by it, a wrong absence)
        for _ in range(12):
            at(*ring(42, 70))
        if pinned:
            at(tx + 1, ty + 1)
        if kind == "gap":
            x2, y2 = tx - r.uniform(32, 40), ty + r.uniform(-5, 5)
            at(x2, y2)
            if burst:
                for k in range(4):
                    edge("in", tx + 300, ty + 10 * k, life=50 + k, npc=50 + k)
                    ms[0] -= 1000 - 20
            edge("in", x2, y2)
            if burst:
                ms[0] -= 1000 - 20
            ox2, oy2 = tx - 38, ty
            at(ox2, oy2)
            edge("out", ox2, oy2)
        if pulled:
            # the party tags it and drags it 150 yd north to the player, whose plate sees it there, in
            # every interaction distance: in a fight, tagged, targeting, the player on its threat list
            fight = {"tap": False, "combat": True, "target": True, "threat": 2}
            px, py = tx, ty - 150
            at(px, py)
            edge("in", px, py, near=15, calm=fight)
            edge("near", px + 2, py, near=15, calm=fight)
            edge("out", px + 2, py, near=15, calm=fight)
        return T.Places(f, 7, m, 9), f

    for run in range(30):
        tx, ty = rnd.uniform(400, 600), rnd.uniform(400, 600)
        seed = rnd.randrange(1 << 30)
        for name, args in (("a gap", dict(kind="gap")), ("after its last, never attackable", dict(kind="after", peace=True)),
                           ("a burst", dict(kind="gap", burst=True)), ("a window", dict(kind="gap", window=True)),
                           ("pinned", dict(kind="gap", pinned=True)), ("a target out of a fight", dict(kind="gap", targeting=True))):
            p, f = world(seed, tx, ty, **args)
            q, _ = world(seed, tx, ty, foot=False, **args)
            check(holds(p, tx, ty), "15 run %d (%s): the ground it stood on was lost" % (run, name))
            check(squares(p) == squares(q), "15 run %d (%s): its plate missing where the player walked cut its place (%d of %d squares)"
                  % (run, name, squares(p), squares(q)))
        # a target sighting naming its life bounds that life (one place), never a spot beside it
        p, f = world(seed, tx, ty, kind="gap", glimpse=True)
        sights = f.sights[9]
        check(not (sights and sights[7]), "15 run %d (a glimpse of a life): kept as a sighting of its own" % run)
        check(holds(p, tx, ty) and len(things(p)) == 1 and len(list(p.spots.values())) == 1,
              "15 run %d (a glimpse of a life): not one spot where it stood (%d places)" % (run, len(things(p))))
        # pulled (the player, 2026-12-04: "the undisturbed state has much higher confidence"): its
        # sightings in a fight where it was dragged place nothing and never make it a roamer; its
        # undisturbed ones still place it
        p, f = world(seed, tx, ty, kind="gap", pulled=True)
        check(holds(p, tx, ty), "15 run %d (pulled): the ground it stood on was lost" % run)
        check(not holds(p, tx, ty - 150), "15 run %d (pulled): placed where it was dragged" % run)
        check(not p.moved, "15 run %d (pulled): dragged in a fight, called a roamer" % run)
    check(T.When is None and T.During is None and T.Sizes is None,
          "15: holiday-guessing APIs (T.When / T.During / T.Sizes) must not exist")


def kept_looks(lua, G, T, rnd, check):
    """A session's look counts kept (T.LooksKept) and read by the next, which folded more points since,
    count each square's looks exactly as a session counting them all afresh."""
    m = G.Map(1000, 1000)
    head = {"kind": "session", "schema": 19, "time": 1, "start": "login", "nameplateShowFriendlyNpcs": "1",
            "nameplateShowEnemies": "1", "nameplateShowEnemyMinus": "1", "nameplateShowAll": "1",
            "nameplateShowOffscreen": "1", "nameplateMaxDistance": "45"}
    text = lua.eval("""function(a)
        if not a then return "-" end
        local js = {}
        for j in pairs(a.looks) do js[#js + 1] = j end
        table.sort(js)
        local o = {}
        for _, j in ipairs(js) do
            local is = {}
            for i in pairs(a.looks[j]) do is[#is + 1] = i end
            table.sort(is)
            for _, i in ipairs(is) do o[#o + 1] = j .. "," .. i .. "=" .. a.looks[j][i] end
        end
        return table.concat(o, ";")
    end""")
    store = lua.eval("""function()
        local kept = {}
        return function(map) return kept[map] end, function(map, _, final, cells) kept[map] = { final = final, cells = cells } end
    end""")
    for run in range(4):
        r = random.Random(rnd.randrange(1 << 30))
        points = [(500 + r.uniform(-60, 60), 500 + r.uniform(-60, 60)) for _ in range(80)]

        def fold(n):
            f = T.Facts()
            T.Add(f, lua.table_from(head), 1, "s", 45)
            T.Add(f, lua.table_from(dict(CALM, kind="edge", edge="in", npc=9, life=1, near=15, dead=False, loading=False,
                                         map=7, x=500, y=500, ms=1)), 1, "s", 45)
            for t, (x, y) in enumerate(points[:n]):
                T.Add(f, lua.table_from({"kind": "at", "map": 7, "x": x, "y": y}), 2 + t, "s", 45)
            return f
        read, write = store()
        # the first session: the journal held 50 points, 10 more came in play
        T.LooksKept(read, write)
        first = fold(50)
        T.JournalPublished(first)
        for t, (x, y) in enumerate(points[50:60]):
            T.Add(first, lua.table_from({"kind": "at", "map": 7, "x": x, "y": y}), 60 + t, "s", 45)
        T.Occupancy(first, 7, m, 9)
        # the next: the journal holds 70, read on the kept counts; and the same counted afresh
        nxt = fold(70)
        T.JournalPublished(nxt)
        kept = text(T.Occupancy(nxt, 7, m, 9))
        T.LooksKept(None, None)
        fresh = text(T.Occupancy(fold(70), 7, m, 9))
        check(kept == fresh and kept != "-", "15c looks %d: counts read on kept ones differ from counted afresh" % run)
    T.LooksKept(None, None)


def occupancy(lua, G, T, rnd, check):
    """15b: occupancy (the player, 2026-12-04: "if I've walked in places x y z and almost never see an
    orphan in place a from distance b, surely you can narrow it down"): a roamer that spends most
    moments in a room and some at its door, the player walking round the room, round ground far
    off and round ground beside it that its rings reach. Each square's looks (trusted path points within Grid.REACH of it) and moments it was there
    (a plate of it showing, the square's middle within its ring round the player then: the calm
    edges' interaction distances held until the next changed them, the plate's reach) are exactly a
    model's; the room is held more than the door, and the far ground looked at often never."""
    reach = 45
    near = [(T.NEAR[i][1], T.NEAR[i][2]) for i in range(1, 5)]
    plate_hi = reach + T.PLATE
    R, S = G.REACH, G.SHAPE
    for run in range(6):
        r = random.Random(rnd.randrange(1 << 30))
        m = G.Map(1000, 1000)  # a yard a thousandth
        f = T.Facts()
        head = {"kind": "session", "schema": 19, "time": 1, "start": "login"}
        head.update({"nameplateShowFriendlyNpcs": "1", "nameplateShowEnemies": "1", "nameplateShowEnemyMinus": "1",
                     "nameplateShowAll": "1", "nameplateShowOffscreen": "1", "nameplateMaxDistance": "45"})
        T.Add(f, lua.table_from(head), 1, "s", reach)
        looks, there = {}, {}
        shown, bits, ms = False, None, 0
        room, door, far = (500.0, 500.0), (520.0, 500.0), (620.0, 500.0)
        side = (500.0, 548.0)  # beyond its plate from the room, inside where its rings reach: looked at, never there

        def squares(px, py):
            for j in range(math.floor((py - R) / S), math.floor((py + R) / S) + 1):
                for i in range(math.floor((px - R) / S), math.floor((px + R) / S) + 1):
                    d2 = ((i + 0.5) * S - px) ** 2 + ((j + 0.5) * S - py) ** 2
                    if d2 <= R * R:
                        yield i, j, d2
        for t in range(400):
            # the player: round the room most moments, round the far ground and the side the rest
            base = far if t % 5 == 0 else side if t % 5 == 1 else room
            px, py = base[0] + r.uniform(-8, 8), base[1] + r.uniform(-8, 8)
            # it: in the room four moments in five, at its door the fifth
            c = door if r.random() < 0.2 else room
            cx, cy = c[0] + r.uniform(-2, 2), c[1] + r.uniform(-2, 2)
            d = math.hypot(cx - px, cy - py)
            b = sum(1 << i for i, (lo, hi) in enumerate(near) if d <= (lo + hi) / 2)
            ms += 1000
            rec = dict(CALM, npc=9, life=1, dead=False, loading=False, map=7, x=px, y=py, ms=ms, kind="edge", near=b, speed=2)
            if d <= 40 and not shown:
                T.Add(f, lua.table_from(dict(rec, edge="in")), t, "s", reach)
                shown, bits = True, b
            elif d <= 40 and b != bits:
                T.Add(f, lua.table_from(dict(rec, edge="near")), t, "s", reach)
                bits = b
            elif d > 40 and shown:
                T.Add(f, lua.table_from(dict(rec, edge="out")), t, "s", reach)
                shown = False
            T.Add(f, lua.table_from({"kind": "at", "map": 7, "x": px, "y": py}), t, "s", reach)
            # the model: a look at every square within reach; there where its ring holds the middle
            lo, hi = 0.0, float(plate_hi)
            for i, (a, z) in enumerate(near):
                if bits is not None and bits & (1 << i):
                    hi = min(hi, z)
                else:
                    lo = max(lo, a)
            for i, j, d2 in squares(px, py):
                looks[(i, j)] = looks.get((i, j), 0) + 1
                if shown and lo * lo <= d2 <= hi * hi:
                    there[(i, j)] = there.get((i, j), 0) + 1
        occ = T.Occupancy(f, 7, m, 9)
        check(occ is not None, "15b run %d: no square counted a look (the live shape: every look dropped)" % run)
        if occ is None:
            continue
        got = {}
        lua.eval("function(T, a, fn) T.OccEach(a, fn) end")(T, occ, lambda i, j, n, t: got.__setitem__((i, j), (n, t)))
        want = {k: (n, there.get(k, 0)) for k, n in looks.items()}
        bad = [k for k in set(got) | set(want) if got.get(k) != want.get(k)]
        check(not bad, "15b run %d: occupancy %s at %s, the model %s (%d squares differ)"
              % (run, bad and got.get(bad[0]), bad and bad[0], bad and want.get(bad[0]), len(bad)))

        def share(pt):
            k = (math.floor(pt[0] / S), math.floor(pt[1] / S))
            n, h = want.get(k, (0, 0))
            return h / n if n else None, n
        sr, _ = share(room)
        sd, _ = share(door)
        sf, nf = share(far)
        check(sr is not None and sd is not None and sr > sd, "15b run %d: the room held it %s of its looks, the door %s" % (run, sr, sd))
        check(sf == 0 and nf >= 10, "15b run %d: the far ground, looked at %d times, held it %s" % (run, nf, sf))
        # kept until it grows: asked again, the same answer; a point more, made again
        same = lua.eval("function(a, b) return rawequal(a, b) end")
        check(same(T.Occupancy(f, 7, m, 9), occ), "15b run %d: asked again with nothing new, made again" % run)
        T.Add(f, lua.table_from({"kind": "at", "map": 7, "x": 500, "y": 500}), 999, "s", reach)
        check(not same(T.Occupancy(f, 7, m, 9), occ), "15b run %d: a point more, the old answer kept" % run)
        # where it may be while it moves (T.Tiers): the room, where it was four moments in five, Weakly
        # at least; Sure never the far ground, looked at ten times and more and never holding it
        p = T.Places(f, 7, m, 9)
        check(p.moved, "15b run %d: the roamer never proved it moved" % run)
        tiers = T.Tiers(f, 7, m, 9, p.movers, lua.eval("function() end")) if p.movers else None
        check(tiers and tiers.weak and G.InShape(tiers.weak, room[0] / 1000 * m.w, room[1] / 1000 * m.h), "15b run %d: the room is not in its Weakly ground" % run)
        check(not (tiers and tiers.sure and G.InShape(tiers.sure, far[0] / 1000 * m.w, far[1] / 1000 * m.h)), "15b run %d: the far ground, never holding it, is Sure" % run)


def plate_samples(check):
    """The same list live and replayed, including a burst-sized crowd of one species.
    No edge can carry its previous ring into an empty or unread sample."""
    head = dict(TRUSTED, schema=SCHEMA, time=1, character="c1", instance="none")
    settings = {k: v for k, v in head.items() if k.startswith("nameplate")}
    rows = [dict(npc=9, life=i, near=15, dead=False, tap=False, combat=False, threat=-1, mine=False,
                 speed=0, runspeed=7, range={339: 1}) for i in range(1, 7)]
    sample = dict(settings, kind="at", map=7, art=1, x=500, y=500, ms=20000, sample=1, mounted=False,
                  eligible=True, restricted=False, complete=True, loading=False, missing=0, rows=rows)
    # A fifth edge can revoke the last look without growing the path.
    first = [(1, head), (2, dict(sample, ms=1000, rows=[]))]
    burst = [(2, dict(kind="edge", edge="in", map=7, art=1, x=500, y=500, npc=11, life=i, loading=False, ms=1000+i))
             for i in range(1, 6)]
    for warm in (False, True):
        g = fold_world(first, [])
        c = g.HarvestChecklist
        f, m = c.Facts(), c.Grid.Map(600, 600)
        held = c.Places.Occupancy(f, 7, m, 9) if warm else None
        for t, rec in burst:
            g.NOW = t
            g.LIVE(to_lua(g._LUA, rec))
        check(f.paths[7].n == 1 and f.pathRev[7] == 2 and not f.paths[7].ok[1], "burst missed provisional point")
        check(not c.Places.OccupancyKept(f, 7, 9)[1], "revoked occupancy still fresh")
        check(c.Places.Occupancy(f, 7, m, 9) is None, "warm and cold occupancy disagree")
        if warm:
            check(c.Places.OccAt(held, 75, 75) == (1, 0), "published denominator mutated")

    for cut in (0, len(first), len(first) + len(burst)):
        events = first + burst
        g = fold_world(events[:cut], events[cut:])
        c = g.HarvestChecklist
        f, m = c.Facts(), c.Grid.Map(600, 600)
        check(f.pathRev[7] == 2 and not f.paths[7].ok[1], "burst did not revoke the look")
        check(c.Places.Occupancy(f, 7, m, 9) is None, "revoked look survived replay")

    recs = [(1, head), (2, dict(kind="rungs", rows=[dict(spell=339, min=0, max=5)])), (20, sample),
            (21, dict(sample, sample=2, rows=[])),
            (22, dict(sample, sample=3, x=800, complete=False, missing=1, rows=[dict(rows[0], tap=None)])),
            (23, dict(sample, sample=4, x=800, restricted=True, eligible=False, complete=False, missing=None, rows=None)),
            (24, dict(kind="layer", map=7)), (24, dict(sample, sample=5, rows=[dict(rows[0], dead=True)])),
            (25, dict(sample, sample=6, art=2, rows=[])),
            (26, dict(head, time=26, start="on")), (27, dict(sample, sample=7, art=2, rows=[]))]
    for journal, live in ((recs, []), ([], recs)):
        g = fold_world(journal, live)
        c = g.HarvestChecklist
        f = c.Facts()
        path = f.paths[7]
        check(plain(path.ok) == [True, True, False, False, True, True, True], "snapshot completeness or burst")
        check(plain(path.sk) == ["1#1", "1#1", "1#1", "1#2", "1#3", "1#4", "1#5"],
              "snapshot did not split on restriction, layer, art and recording boundaries")
        check(f.lifeAt[9].n == 6, "identical species collapsed")
        for i in range(1, f.lifeAt[9].n + 1):
            life = c.Places.LifeAt(f, 9, i)
            check(len(life.events) == 1 and life.events[1].hi == 8.7, "stale plate or lost spell range")
        check(bool(plain(c.Whole(7))), "the six simultaneous rows tripped Checklist culling")
        m = c.Grid.Map(600, 600)
        occ = c.Places.Occupancy(f, 7, m, 9)
        i = int(300 / c.Grid.SHAPE)
        check(c.Places.OccAt(occ, i, i) == (5, 1), "snapshot rings leaked across samples")


def hold_snapshots(lua, G, T, rnd, check):
    """Mid-walk "hold" snapshots shrink the solved region of a calm mob walked past without crossing
    Ring A (near == 0 throughout), while keeping the true spot inside, and simultaneous "hold" edges
    across many open plates never trigger a culling burst in Places.lua or Checklist.lua."""
    m = G.Map(1000, 1000)
    head = dict(TRUSTED, schema=28)
    # 1. Walking straight past a stationary mob at perpendicular distance 32..36 yd (always > 30.6 yd
    # Ring A, < 41 yd plate reach): only "in" and "out" leave a wide blur; mid-walk "hold" snapshots
    # add intermediate exclusion circles (near == 0 -> > 26.4 yd) and plate-reach upper bounds
    # (<= 50.9 yd), strictly shrinking the solved area while still containing the mob's true spot.
    for run in range(20):
        tx, ty = rnd.uniform(400, 600), rnd.uniform(400, 600)
        perp = rnd.uniform(32.0, 35.0)
        half_chord = math.sqrt(40.0 * 40.0 - perp * perp)
        xs = [tx - half_chord + 2 * half_chord * k / 4 for k in range(5)]  # in, 3 mid-walk holds, out
        py = ty - perp

        def solve(with_hold):
            f = T.Facts()
            T.Add(f, lua.table_from(head), 1, "s", 45)
            T.Add(f, lua.table_from(dict(CALM, kind="edge", edge="in", npc=9, life=1, near=0, dead=False,
                                         loading=False, map=7, x=xs[0], y=py, ms=1000, mine=False)), 2, "s", 45)
            if with_hold:
                for idx, px in enumerate(xs[1:-1], 1):
                    T.Add(f, lua.table_from({"kind": "at", "map": 7, "x": px, "y": py, "ms": 1000 + idx * 1000}),
                          2 + idx, "s", 45)
                    T.Add(f, lua.table_from(dict(CALM, kind="edge", edge="hold", npc=9, life=1, near=0, dead=False,
                                                 loading=False, map=7, x=px, y=py, ms=1000 + idx * 1000, mine=False)),
                          2 + idx, "s", 45)
            T.Add(f, lua.table_from(dict(CALM, kind="edge", edge="out", npc=9, life=1, near=0, dead=False,
                                         loading=False, map=7, x=xs[-1], y=py, ms=6000, mine=False)), 7, "s", 45)
            p = T.Places(f, 7, m, 9)
            places = list(p.spots.values()) + list(p.areas.values())
            squares = sum(T.Shape(a).n for a in places if T.Shape(a))
            holds = any(T.Shape(a) and G.InShape(T.Shape(a), tx, ty) for a in places)
            rad = places[0].r if places else None
            return p.moved, holds, squares, rad

        moved0, holds0, sq0, r0 = solve(False)
        moved1, holds1, sq1, r1 = solve(True)
        check(not moved0 and not moved1, "hold run %d: stationary mob called moved (%s, %s)" % (run, moved0, moved1))
        check(holds0 and holds1, "hold run %d: true spot lost (%s, %s)" % (run, holds0, holds1))
        check(sq1 < sq0 and r1 < r0, "hold run %d: mid-walk snapshots did not shrink region (%d sq r=%.1f vs %d sq r=%.1f)"
              % (run, sq1, r1 or -1, sq0, r0 or -1))

    # 2. Six simultaneous "hold" edges at the exact same ms (exceeding BURST = 5) must NOT trigger a
    # culling burst in Places.lua (path point stays ok) or Checklist.lua (fog cells still seen).
    f = T.Facts()
    T.Add(f, lua.table_from(head), 1, "s", 45)
    for k in range(1, 7):
        T.Add(f, lua.table_from(dict(CALM, kind="edge", edge="in", npc=k, life=k, near=0, dead=False,
                                     loading=False, map=7, x=500, y=500, ms=1000 * k, mine=False)), k, "s", 45)
    T.Add(f, lua.table_from({"kind": "at", "map": 7, "x": 510, "y": 500, "ms": 20000}), 20, "s", 45)
    for k in range(1, 7):
        T.Add(f, lua.table_from(dict(CALM, kind="edge", edge="hold", npc=k, life=k, near=0, dead=False,
                                     loading=False, map=7, x=510, y=500, ms=20000, mine=False)), 20, "s", 45)
    T.Add(f, lua.table_from({"kind": "at", "map": 7, "x": 520, "y": 500, "ms": 21000}), 21, "s", 45)
    ok = list(f.paths[7].ok.values())
    check(ok == [True, True], "hold burst: Places.lua marked path points %s after 6 simultaneous hold edges" % ok)

    # Checklist.lua live stream: 6 simultaneous "hold" edges at same ms do not drop the path point
    recs = [(1, dict(head, time=1, character="c1", instance="none"))]
    for k in range(1, 7):
        recs.append((k, dict(CALM, kind="edge", edge="in", npc=k, life=k, near=0, dead=False,
                             loading=False, map=7, x=500, y=500, ms=1000 * k, mine=False)))
    recs.append((20, {"kind": "at", "map": 7, "x": 510, "y": 500, "ms": 20000}))
    for k in range(1, 7):
        recs.append((20, dict(CALM, kind="edge", edge="hold", npc=k, life=k, near=0, dead=False,
                             loading=False, map=7, x=510, y=500, ms=20000, mine=False)))
    g = fold_world(recs, [])
    whole = len(plain(g.HarvestChecklist.Whole(7)) or {})
    check(whole > 0, "hold burst: Checklist.lua dropped path point after 6 simultaneous hold edges (whole=%d)" % whole)


def facts(lua, M, Rec, T, rnd, run, check):
    """9: T.Add says a change exactly when the facts changed, and the facts from the records as
    Harvest hands them over equal those from the same records written and read back."""
    MAP = 7
    npcs, objs = list(range(1, 9)), list(range(101, 105))
    reach = rnd.choice([0, 30, 45, 60])
    sessions = []
    for n in range(rnd.randint(1, 3)):
        head = {"kind": "session", "time": 100 * n + 1, "schema": SCHEMA, "character": "c1", "nameplateMaxDistance": str(reach)}
        recs = [record(rnd, rnd.choice([MAP, MAP, MAP, 8]), rnd.choice(npcs), rnd.choice(objs)) for _ in range(rnd.randint(0, 30))]
        sessions.append((head, recs))
    dump = lua.eval(DUMP)
    f = T.Facts()
    for n, (head, rs) in enumerate(sessions):
        for i, r in enumerate(rs):
            before = dump(f)
            said = T.Add(f, to_lua(lua, r), head["time"] + 1 + i, "s%d" % n, reach)
            check(bool(said) == (dump(f) != before), "run %d: T.Add said %s for %s" % (run, said, r))
    back = T.Facts()
    for n, (head, rs) in enumerate(sessions):
        text = "\n".join([M.Line(to_lua(lua, head), 0)] + [M.Line(to_lua(lua, r), 1 + i) for i, r in enumerate(rs)])

        def each(r, t, scope="s%d" % n):
            if r["kind"] != "session":
                T.Add(back, r, t, scope, reach)
        Rec.Read(text, each)
    check(dump(f) == dump(back), "run %d: the facts read back differ" % run)


if __name__ == "__main__":
    main()
