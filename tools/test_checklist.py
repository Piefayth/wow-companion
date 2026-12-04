"""Property tests for the checklist: its ground (addon/Harvest_Checklist/Grid.lua), its reading of
Harvest's journal (Records.lua) and its cells' questions (QuestionRules.lua).

    python -I tools/test_checklist.py [runs] [seed]      (needs `pip install lupa`)

They run under Lua 5.1 (as the game's). For random maps and path points:
  1. a cell called seen lies wholly within RADIUS of wherever the player stood: anywhere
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
  7. Visit calls a seen cell whole (missing nothing) exactly when every nameplate setting
     showed and reached all of it, else names each lack
  6. Tiles covers every cell with the walking maps' tiles, and Ground puts a cell in ground,
     water or missed exactly when a tile cell of that value overlaps it, and in levels exactly
     when a ground or water one whose surfaces lie more than the level apart does; a tile cell
     whose middle the game puts on another map (own) is none of those, only elsewhere, naming
     that map; Kind calls a cell ground over water over unreachable over elsewhere over none;
     with the levels' heights, each such surface is a patch of every cell it overlaps
  11. Lifted calls a level's patch seen from a path point only when all of the patch lies within
     the reach, in 3D, of anywhere the player stood (the point's rounding, the height's error),
     and does call it seen from a point standing on it; schema 8's at line reads with its height
  12. Checklist.lua, on stand-ins of the game and of Polestar's walking maps giving the levels'
     heights: a stacked cell's patches are each seen exactly when a path point with a height,
     read back from the journal or live, came within reach of it (Lifted), its levels answered
     when the last is, at that point's time; without heights in the walking maps, levels unknown
For random records of what Harvest saw and a random database of roles and quests (or none):
  8. a cell's questions are exactly those an independent statement of the rules gives (plan.md
     6.1: about the things Harvest saw there, never one only the database names: what a vendor
     sells, a trainer teaches, a giver offers, whether an unknown friendly creature has a
     window, the objects and gathering nodes opened there, what a creature the player could
     attack or killed drops (never asked of one recorded neither); T4 the
     character's side, class and unlocked vendors), each answered exactly when Harvest's
     records answer it, with what they said and when, in T.Before's order (open first), a
     creature listed once in every cell one of its places overlaps: the circle its record's bound
     allows round where the player stood (a vignette its own spot), the one database spawn inside
     it when there is one, a place holding a smaller one of the creature left out; its things a
     spot for each group of overlapping places no wider than T.SPOT, an area for each wider; a question
     carries no completion of any kind; and Sources.lua with no Polestar answers nothing (no
     ground, no reach)
  13. a record bounds a creature's distance by what it read (the plates' reach, the interaction
     distances, the spell ranges): Region never loses a point every bound allows and is nil
     only when no point is allowed; a creature standing still is one spot where it stood from its
     edges, one that moved is called moved and drawn where it roams, each patch holding where it
     stood at that record; a life one GUID names in two UI sessions is one life
  9. T.Add says a change exactly when the facts changed, and the facts from the records as
     Harvest hands them over equal those from the same records written and read back
  10. no file of the addon but Sources.lua names Polestar (what the tab shows, never "complete",
     is tools/test_checklist_window.py's)
"""
import glob
import math
import os
import random
import re
import sys

from lupa import lua51

HERE = os.path.dirname(os.path.abspath(__file__))
ADDON = os.path.join(HERE, "..", "addon", "Harvest_Checklist")
GRID = os.path.join(ADDON, "Grid.lua")
MODEL = os.path.join(HERE, "..", "addon", "Harvest", "Model.lua")
# the schema Harvest writes now, as Journal.lua states it
SCHEMA = int(re.search(r"local SCHEMA = (\d+)", open(os.path.join(HERE, "..", "addon", "Harvest", "Journal.lua"), encoding="utf-8").read()).group(1))


def plain(v):
    """A Lua value as Python: a table as a dict, or a list when its keys are 1..n (none: empty)."""
    if hasattr(v, "items") and not isinstance(v, (dict, str)):
        d = {k: plain(x) for k, x in v.items()}
        if all(isinstance(k, int) for k in d) and sorted(d) == list(range(1, len(d) + 1)):
            return [d[i] for i in range(1, len(d) + 1)]
        return d
    return v


def to_lua(lua, v):
    if isinstance(v, dict):
        return lua.table_from({k: to_lua(lua, x) for k, x in v.items() if x is not None})
    if isinstance(v, list):
        return lua.table_from([to_lua(lua, x) for x in v])
    return v


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 300
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(1 << 30)
    rnd = random.Random(seed)
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute("Harvest = {}")
    M = lua.execute(open(MODEL, encoding="utf-8").read())
    G = lua.execute(open(GRID, encoding="utf-8").read())
    Rec = lua.execute(open(os.path.join(ADDON, "Records.lua"), encoding="utf-8").read())
    Rules = lua.execute(open(os.path.join(ADDON, "QuestionRules.lua"), encoding="utf-8").read())
    R, S = G.RADIUS, G.CELL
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
        everyone = sorted((math.hypot((c % cols + 0.5) * S - qx, (c // cols + 0.5) * S - qy), c)
                          for c in range(cols * rows) if c not in seen)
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
        # 7: a seen cell is whole (missing 0) exactly when friendly, enemy and minor enemies'
        # plates showed, always, and reached all of it; else missing names each lack; Both keeps
        # what two share; a header without a setting lacks it
        header = {name: rnd.choice(["0", "1", "1", None]) for name in
                  ("nameplateShowFriendlyNpcs", "nameplateShowEnemies", "nameplateShowEnemyMinus", "nameplateShowAll")}
        header["nameplateMaxDistance"] = rnd.choice(["0", "20", "30", "40", "45", "60", None])
        plates = G.Plates(lua.table_from({k: v for k, v in header.items() if v is not None}))
        check(bool(G.Every(plates)) == all(header[n] == "1" for n in header if n != "nameplateMaxDistance"),
              "run %d: Every(%s)" % (run, header))
        near = []
        G.Seen(m, x, y, lambda c: near.append(int(c)), min(R, plates.reach) if plates.reach else 0.001)
        visits = {}
        G.Visit(m, x, y, plates, lambda c, miss: visits.__setitem__(int(c), int(miss)))
        check(sorted(visits) == sorted(got), "run %d: Visit's cells are not Seen's" % run)
        for c, miss in visits.items():
            want_miss = ((0 if header["nameplateShowFriendlyNpcs"] == "1" else 1) + (0 if header["nameplateShowEnemies"] == "1" else 2)
                         + (0 if c in near else 4) + (0 if header["nameplateShowEnemyMinus"] == "1" else 8)
                         + (0 if header["nameplateShowAll"] == "1" else 16))
            check(miss == want_miss, "run %d: cell %d missing %d, want %d (%s)" % (run, c, miss, want_miss, dict(plates)))
        a, b = rnd.randrange(32), rnd.randrange(32)
        check(G.Both(a, b) == (a & b), "run %d: Both(%d, %d)" % (run, a, b))
        # 6: the walking maps' tiles cover every cell, and a cell is in a value's set exactly when
        # a tile cell of that value overlaps it, in levels exactly when a ground or water one
        # spread more than the level does (by a search of every tile cell)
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
        values = [rnd.choice([0, 0, 0, 1, 2, 3]) for _ in range(C * C)]
        spreads = [rnd.choice([0, 10, 44, 45, 46, 120, 255]) for _ in range(C * C)]
        level = 45
        sets = ("ground", "water", "missed", "levels")
        into = lua.table_from({k: lua.table() for k in sets})
        given = rnd.random() < 0.5
        floors = {p: [rnd.uniform(-50, 300) for _ in range(rnd.randint(1, 3))] for p in range(1, C * C + 1) if spreads[p - 1]}
        # with own: the game puts the ground west of a line on another map (or on none), and a
        # walking-map cell whose middle lies there is none of this map's, only "elsewhere"
        other, line = rnd.choice([None, 77, False]), rnd.uniform(0, w)
        own = (lambda east, south: other if east < line else None) if other is not None else None
        G.Ground(m, top, left, bytes(values), x0, y0, cs, C, bytes(spreads), level, into, to_lua(lua, floors) if given else None, own)
        patches = {int(c): sorted((round(q["e"], 6), round(q["s"], 6), q["z"]) for q in plain(l)) for c, l in (into.floors or lua.table()).items()}
        want_patches = {}
        got = {k: {int(c) for c in into[k].keys()} for k in sets}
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
                away = own is not None and (u0 + u1) / 2 < line
                # every cell within a cell's side of the ground cell, each tested exactly
                for row in range(max(0, int(v0 // S) - 1), min(rows, int(v1 // S) + 2)):
                    for col in range(max(0, int(u0 // S) - 1), min(cols, int(u1 // S) + 2)):
                        bx0, by0, bx1, by1 = box(row * cols + col)
                        if bx0 < u1 and u0 < bx1 and by0 < v1 and v0 < by1:
                            if away:
                                want_away[row * cols + col] = other
                                continue
                            want[sets[v - 1]].add(row * cols + col)
                            if v != 3 and spreads[i * C + j] > level:
                                want["levels"].add(row * cols + col)
                                if given:
                                    want_patches.setdefault(row * cols + col, []).extend(
                                        (round((u0 + u1) / 2, 6), round((v0 + v1) / 2, 6), z) for z in floors[i * C + j + 1])
        for k in sets:
            check(got[k] == want[k], "run %d: %s in %s, overlapped %s" % (run, k, sorted(got[k] - want[k])[:5], sorted(want[k] - got[k])[:5]))
        check(got_away == want_away, "run %d: elsewhere %s, want %s" % (run, sorted(got_away.items())[:5], sorted(want_away.items())[:5]))
        check(patches == {c: sorted(l) for c, l in want_patches.items()},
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
        for c in range(cols * rows):
            kind = G.Kind(into, c)
            want_kind = ("ground" if c in want["ground"] else "water" if c in want["water"]
                         else "unreachable" if c in want["missed"] else "elsewhere" if c in want_away else "none")
            check(kind == want_kind, "run %d: cell %d is %s, want %s" % (run, c, kind, want_kind))
    for run in range(runs):
        if len(problems) > 10:
            break
        questions(lua, M, G, Rec, Rules, random.Random(rnd.randrange(1 << 30)), run, check)
    # 13: a sighting bounds its creature by the interaction distances (Harvest's `near` bits:
    # within each set, past each not) and a nameplate's by the plates' reach (and T.PLATE); one
    # with no bound on how far is no place
    cellOf = lua.eval("function(map, x, y) return 0 end")
    n1, n2, plate = Rules.NEAR[1], Rules.NEAR[2], Rules.PLATE
    for via, near, reach, want in (("target", 9, None, (n2[1], n1[2])), ("plate", None, 45, (0, 45 + plate)),
                                   ("plate", 9, 45, (n2[1], n1[2])), ("mouse", 0, None, None), ("plate", 15, 45, (0, n2[2])),
                                   ("plate", 0, 45, (n1[1], 45 + plate))):
        f = Rules.Facts()
        rec = {"kind": "unit", "via": via, "npc": 9, "map": 7, "x": 1, "y": 2}
        if near is not None:
            rec["near"] = near
        Rules.Add(f, lua.table_from(rec), cellOf, 100, "c1", reach)
        got = lua.eval("function(f) local l = f.sights[9] and f.sights[9][7] and f.sights[9][7][1] return l and l.lo, l and l.hi end")(f)
        got = None if got[0] is None else tuple(got)
        check(got == want, "13: %s seen with near %s and plates' reach %s bounds %s, want %s" % (via, near, reach, got, want))
    regions(lua, G, Rules, rnd, check)
    inside(check)
    states = set()
    for run in range(max(10, runs // 10)):
        states |= stacked(random.Random(rnd.randrange(1 << 30)), run, check)
    check(states == {"open", "answered", "unknown"}, "12: the stacked cells drawn were only %s" % sorted(states))
    # 8: the adapter with no Polestar answers nothing
    lua.execute("issecretvalue = nil Polestar = nil Polestar_NavEngine = nil")
    lua.execute(open(os.path.join(ADDON, "Game.lua"), encoding="utf-8").read())
    S = lua.execute(open(os.path.join(ADDON, "Sources.lua"), encoding="utf-8").read() + "\nreturn HarvestChecklist.Sources")
    check(S.State() == "absent" and S.Npc(1) is None and S.Object(1) is None
          and not S.HasGround() and S.Ground(1, 0, 0) is None and S.Reach(1, lua.table()) is None
          and S.Quest(1) is None and S.Starts(1) is None and S.Ends(1) is None,
          "Sources answers without Polestar")
    # 10: Polestar is named only by the adapter
    for path in glob.glob(os.path.join(ADDON, "*.lua")) + glob.glob(os.path.join(ADDON, "*.toc")):
        name = os.path.basename(path)
        if name != "Sources.lua":
            check("Polestar" not in open(path, encoding="utf-8").read(), "%s names Polestar" % name)
    for p in problems:
        print("FAIL", p)
    print("%d runs, seed %d: %s" % (runs, seed, "ok" if not problems else "%d problems" % len(problems)))
    sys.exit(1 if problems else 0)


# the game as Checklist.lua reads it: one zone of 600 by 600 yd, its top left at world 5000, 5000
STAGE = """
local frames = {}
function CreateFrame() local f = { scripts = {} } function f:SetScript(k, fn) self.scripts[k] = fn frames[self] = true end function f:RegisterEvent() end function f:UnregisterAllEvents() end return f end
function RUN() for _ = 1, 10000 do local any = false for f in pairs(frames) do local fn = f.scripts.OnUpdate if fn then any = true fn(f, 0.01) end end if not any then return end end end
debugprofilestop = function() return os.clock() * 1000 end
GetTime = function() return os.clock() end
InCombatLockdown = function() return false end
GetServerTime = function() return NOW end
geterrorhandler = function() return error end
CreateVector2D = function(x, y) return { x = x, y = y } end
Enum = { UIMapType = { Zone = 3 } }
C_CVar = { GetCVar = function(k) return k == "nameplateMaxDistance" and "45" or "1" end }
C_Map = { GetMapWorldSize = function() return 600, 600 end, GetMapInfo = function(map) return { mapID = map, mapType = 3 } end,
	GetWorldPosFromMapPos = function() return 1, { x = 5000, y = 5000 } end,
	GetMapInfoAtPosition = function(map) return { mapID = map } end }
local takers = {}
Harvest.On = function(fn) takers[#takers + 1] = fn end
function LIVE(rec) for _, fn in ipairs(takers) do fn(rec) end end
"""


def inside(check):
    """14: what is recorded inside an instance (the header's or an instance line's type not
    "none") stands on no map's cells: a walk there sees nothing; one after leaving does."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    g = lua.globals()
    lua.execute("Harvest = {}")
    M = lua.execute(open(MODEL, encoding="utf-8").read())
    lua.execute(STAGE)
    g.HarvestDB = lua.table_from({"seq": 0, "chunks": lua.table()})
    g.HarvestCharacterDB = lua.table_from({"id": "c1"})
    g.NOW = 1000
    for name in ("Game.lua", "Grid.lua", "Records.lua", "Sources.lua", "Checklist.lua"):
        lua.execute(open(os.path.join(ADDON, name), encoding="utf-8").read())
    Cl = g.HarvestChecklist
    Cl.Read()
    g.RUN()
    head = {"kind": "session", "time": 100, "schema": SCHEMA, "nameplateMaxDistance": "45", "nameplateShowFriendlyNpcs": "1",
            "nameplateShowEnemies": "1", "nameplateShowEnemyMinus": "1", "nameplateShowAll": "1", "instance": "party"}

    def whole():
        return len(plain(Cl.Whole(7)) or {})
    g.LIVE(to_lua(lua, head))
    g.LIVE(to_lua(lua, {"kind": "at", "map": 7, "x": 300, "y": 300}))
    check(whole() == 0, "14: a walk inside an instance saw %d cells" % whole())
    g.LIVE(to_lua(lua, {"kind": "instance", "type": "none", "id": 0}))
    g.LIVE(to_lua(lua, {"kind": "at", "map": 7, "x": 300, "y": 300}))
    check(whole() > 0, "14: a walk after leaving the instance saw nothing")
    g.LIVE(to_lua(lua, {"kind": "instance", "type": "pvp", "id": 30}))
    n = whole()
    g.LIVE(to_lua(lua, {"kind": "at", "map": 7, "x": 700, "y": 700}))
    check(whole() == n, "14: a walk in a battleground saw cells")


def stacked(rnd, run, check):
    """12: a stacked area of the zone (walking cells of two levels, LOW and LOW + 100 high), walked
    on random levels, half in the journal and half live after the walking maps are read. Every
    fifth run the walking maps give no level's height (so check 12 sees "unknown" whatever the
    seed: drawn at random, ten runs missed it about one seed in nine)."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    g = lua.globals()
    lua.execute("Harvest = {}")
    M = lua.execute(open(MODEL, encoding="utf-8").read())
    lua.execute(STAGE)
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

    lua.execute("""return function(ground) Polestar_NavEngine = { Ground = function(...) return ground(...) end,
        Reach = function() return { Step = function() return true end } end } end""")(ground)
    points = []
    for _ in range(rnd.randint(0, 40)):
        e, so = e0 + rnd.uniform(-30, side + 30), s0 + rnd.uniform(-30, side + 30)
        z = rnd.choice([low, low + 100, low + 50]) + rnd.uniform(-20, 20)
        points.append({"kind": "at", "map": 7, "x": round(e / 600 * 1000), "y": round(so / 600 * 1000),
                       "z": round(z, 1), "ze": rnd.choice([0, 0.02, 2])})
    old, live = points[:len(points) // 2], points[len(points) // 2:]
    head = {"kind": "session", "time": 100, "schema": SCHEMA, "nameplateMaxDistance": "45", "nameplateShowFriendlyNpcs": "1",
            "nameplateShowEnemies": "1", "nameplateShowEnemyMinus": "1", "nameplateShowAll": "1"}
    chunk = "\n".join([M.Line(to_lua(lua, head), 0)] + [M.Line(to_lua(lua, r), i + 1) for i, r in enumerate(old)])
    g.HarvestDB = lua.table_from({"seq": 1, "chunks": lua.table_from({1: chunk})})
    g.HarvestCharacterDB = lua.table_from({"id": "c1"})
    g.NOW = 1000
    for name in ("Game.lua", "Grid.lua", "Records.lua", "Sources.lua", "Checklist.lua"):
        lua.execute(open(os.path.join(ADDON, name), encoding="utf-8").read())
    Cl = g.HarvestChecklist
    Cl.Read()
    g.RUN()
    Cl.Walk(7)
    g.RUN()
    for i, r in enumerate(live):
        g.NOW = 2000 + i
        g.LIVE(to_lua(lua, r))
    G, m = Cl.Grid, Cl.Map(7)
    cols = int(m.cols)
    reach = 45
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
    return states


WHAT = ["merchant", "gossip", "quest"]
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


def random_quest(rnd, q, quests):
    """A quest's conditions as Sources.lua gives them (S.Quest), at random."""
    others = [p for p in quests if p != q]
    c = {"title": "Q%d" % q if rnd.random() < 0.7 else None, "level": rnd.randint(1, 12)}
    if rnd.random() < 0.5:
        c["min"] = rnd.randint(1, 12)
    if rnd.random() < 0.2:
        c["side"] = rnd.choice(["A", "H"])
    if rnd.random() < 0.15:
        c["races"] = {r: True for r in rnd.sample([1, 2, 95], rnd.randint(1, 2))}
    if rnd.random() < 0.15:
        c["classes"] = {r: True for r in rnd.sample([1, 11], 1)}
    for key, p in (("all", 0.4), ("any", 0.2), ("closedBy", 0.15)):
        if rnd.random() < p:
            c[key] = rnd.sample(others, rnd.randint(1, 2))
    if rnd.random() < 0.1:
        c["parent"] = rnd.choice(others)
    if rnd.random() < 0.1:
        c["skill"], c["rank"] = 182, rnd.choice([None, 1, 2, 3])
    if rnd.random() < 0.2:
        c["repeatable"] = True
    if rnd.random() < 0.1:
        c["standing"] = {"faction": 72, "standing": 5}
    return {k: v for k, v in c.items() if v is not None}


def ids(rnd, quests, most):
    """Some distinct quests, as Harvest writes a list of them ("id,id"; None for none)."""
    pick = sorted(rnd.sample(quests, rnd.randint(0, most)))
    return ",".join(map(str, pick)) if pick else None


def record(rnd, mp, npc, obj, quests=range(1, 10)):
    """A random record of a kind the tasks read, as Harvest makes it (Model.lua's FIELDS)."""
    quests = list(quests)
    x, y = rnd.randint(0, 1000), rnd.randint(0, 1000)
    kind = rnd.choice(["unit", "unit", "dialog", "dialog", "vendor", "trainer", "handin", "offer", "offer", "loot", "vignette",
                       "kill", "corpse", "at", "done", "done", "log", "level", "skill"])
    if kind == "done":
        return {"kind": kind, "base": rnd.random() < 0.4, "add": ids(rnd, quests, 4), "drop": ids(rnd, quests, 1) if rnd.random() < 0.2 else None}
    if kind == "log":
        return {"kind": kind, "rows": [{"quest": q, "state": rnd.choice(["held", "ready", "ready", "failed"])}
                                       for q in sorted(rnd.sample(quests, rnd.randint(0, 3)))]}
    if kind == "level":
        return {"kind": kind, "level": rnd.randint(1, 12)}
    if kind == "skill":
        return {"kind": kind, "line": rnd.choice([182, 393]), "rank": rnd.randint(1, 3)}
    if kind == "unit":
        return {"kind": kind, "via": rnd.choice(["plate", "soft"]), "npc": npc, "level": 10, "class": "normal",
                "reaction": rnd.randint(1, 8), "map": mp, "x": x, "y": y, "dead": rnd.choice([True, False]),
                "attack": rnd.random() < 0.4}
    if kind == "dialog":
        src = rnd.choice(["npc", "npc", "object"])
        return {"kind": kind, "what": rnd.choice(WHAT), "src": src, "id": npc if src == "npc" else obj, "map": mp, "x": x, "y": y}
    if kind == "vendor":
        return {"kind": kind, "npc": npc, "map": mp, "x": x, "y": y, "hid": rnd.choice([None, 2]),
                "repair": rnd.choice([None, True, False]),
                "rows": [{"item": rnd.randint(1, 99), "price": 5, "stack": 1, "stock": rnd.choice([-1, -1, 0, 3]),
                          "usable": rnd.choice([True, False])} for _ in range(rnd.randint(0, 3))]}
    if kind == "trainer":
        return {"kind": kind, "npc": npc, "map": mp, "x": x, "y": y, "filtered": rnd.choice([True, False, False, None]),
                "hid": rnd.choice([None, None, 1]), "reaction": rnd.randint(4, 8),
                "rows": [dict({"spell": rnd.randint(1, 99), "cost": rnd.choice([0, 10]), "level": rnd.choice([0, 5]),
                               "state": rnd.choice(["available", "unavailable"])}, **({"rank": 35} if rnd.random() < 0.5 else {}))
                         for _ in range(rnd.randint(0, 3))]}
    if kind == "handin":
        src = rnd.choice(["npc", "object"])
        return {"kind": kind, "quest": rnd.choice(quests), "src": src, "id": npc if src == "npc" else obj}
    if kind == "offer":
        src = rnd.choice(["npc", "npc", "object"])
        return {"kind": kind, "src": src, "id": npc if src == "npc" else obj, "window": rnd.choice(["gossip", "greeting", "detail", "progress", "reward"]),
                "hid": rnd.choice([None, None, 1]),
                "rows": [{"quest": q, "state": rnd.choice(["offer", "offer", "active", "ready"])}
                         for q in sorted(rnd.sample(quests, rnd.randint(0, 3)))]}
    if kind == "loot":
        src = rnd.choice(["npc", "object"])
        return {"kind": kind, "window": rnd.choice(["open", "open", "herb", "mine"]) if src == "object" else "kill",
                "src": src, "id": npc if src == "npc" else obj,
                "group": 0, "map": mp, "x": x, "y": y, "copper": 3}
    if kind == "vignette":
        src = rnd.choice(["npc", "object"])
        return {"kind": kind, "vignette": rnd.randint(1, 50), "src": src, "id": npc if src == "npc" else obj,
                "type": 0, "map": mp, "x": x, "y": y}
    if kind == "kill":
        return {"kind": kind, "k": rnd.randint(1, 30), "npc": npc, "group": rnd.choice([0, 0, 2]), "map": mp, "x": x, "y": y}
    if kind == "corpse":
        return {"kind": kind, "k": rnd.randint(1, 30), "npc": npc, "result": rnd.choice(["lootable", "empty", "tagged", "unknown"]),
                "by": "read"}
    return {"kind": "at", "map": mp, "x": x, "y": y}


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


def regions(lua, G, T, rnd, check):
    """13: Region against bounds every point of a random set allows or none does, and a
    creature's place from its edges (Harvest's Edges.lua) as T.Add and T.Map make it."""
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
        for x, y in allowed:
            check(math.hypot(x - reg.x, y - reg.y) <= reg.r + 1e-6,
                  "13 run %d: Region (%.2f, %.2f, r %.2f) loses %s" % (run, reg.x, reg.y, reg.r, (x, y)))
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
    cell_lua = lua.eval("function(m, G) return function(map, x, y) return G.Cell(m, x / 1000 * m.w, y / 1000 * m.h) end end")(m, G)
    mid = [(a + b) / 2 for a, b in ((c[1], c[2]) for c in T.NEAR.values())]
    off = (T.RANGE[1] + T.RANGE[2]) / 2
    who = lua.table_from({"faction": "H", "class": "DRUID", "flagged": lambda q: False, "character": "c1", "now": 1000})
    for run in range(20):
        moves = run % 4 == 3
        f = T.Facts()
        T.Add(f, lua.table_from({"kind": "rungs", "rows": lua.table_from([lua.table_from({"spell": 339, "min": 0, "max": 30}),
                                                                         lua.table_from({"spell": 5185, "min": 8, "max": 25})])}),
              cell_lua, 1, "c1", 45, "s")
        T.Add(f, lua.table_from({"kind": "kill", "k": 1, "npc": 9, "group": 0, "map": 7, "x": 500, "y": 500}), cell_lua, 1, "c1", 45, "s")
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
            rec = {"kind": "edge", "edge": rnd.choice(["in", "near", "range"]), "npc": 9, "life": 1, "near": near, "dead": False,
                   "loading": False, "map": 7, "x": px / m.w * 1000, "y": py / m.h * 1000, "ms": i, "range": lua.table_from(rng)}
            T.Add(f, lua.table_from(rec), cell_lua, 2 + i, "c1", 45, "s")
        got, things = T.Map(f, 7, m, None, who)
        things = list(things.values())
        drops = [q for l in got.values() for q in l.values() if q.kind == "drops"]
        moved = [q for l in got.values() for q in l.values() if q.kind == "moves"]
        check(drops, "13 life %d: the creature is listed nowhere" % run)
        for l in got.values():
            keys = [q.key for q in l.values()]
            check(len(keys) == len(set(keys)), "13 life %d: a cell lists one question twice: %s" % (run, keys))
        if moves:
            check(moved, "13 life %d: a creature that moved is not called moved" % run)
            check([t.kind for t in things] == ["roams"], "13 life %d: one that moved is %s, not where it roams" % (run, [t.kind for t in things]))
            # each patch is where it was at one record: the truth then (before the move or after) inside it
            for t in things:
                for p in (t.patches or {}).values():
                    check(any(math.hypot(p.x - x, p.y - ty) <= p.r + 1e-6 for x in (tx - 80, tx)),
                          "13 life %d: a patch (%.1f, %.1f, r %.1f) where it never stood" % (run, p.x, p.y, p.r))
            continue
        check(not moved, "13 life %d: a creature that stood still is called moved" % run)
        check([t.kind for t in things] == ["spot"], "13 life %d: one that stood still is %s, not one spot" % (run, [t.kind for t in things]))
        for t in things:
            check(math.hypot(t.x - tx, t.y - ty) <= t.r + 1e-6,
                  "13 life %d: placed within %.1f yd of (%.1f, %.1f), it stood %.1f off" % (run, t.r, t.x, t.y, math.hypot(t.x - tx, t.y - ty)))
            # and no wider than its edges allow: the smallest circle round the points every bound
            # allows (eased as Region's search is), a 0.25 yd grid of them (a fixed width here
            # failed where 40 edges left a place 10 yd across, seed 1292)
            cons = [(b.x / 1000 * m.w, b.y / 1000 * m.h, b.lo, b.hi) for l in f.lives.values() for b in l.bounds.values()]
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
                if named:
                    T.Add(f, lua.table_from({"kind": "life", "life": 1, "npc": 9, "guid": "Creature-0-1-1-1-9-00000000AA"}),
                          cell_lua, 10 * s, "c1", 45, scope)
                for i in range(6):
                    a = rnd.uniform(0, 2 * math.pi) if s == 0 else rnd.uniform(math.pi, 2 * math.pi)
                    d = rnd.uniform(3, 25)
                    px, py = tx + d * math.cos(a), ty + d * math.sin(a)
                    near = sum(1 << j for j in range(4) if d <= mid[j])
                    rec = {"kind": "edge", "edge": "near", "npc": 9, "life": 1, "near": near, "dead": False, "loading": False,
                           "map": 7, "x": px / m.w * 1000, "y": py / m.h * 1000, "ms": i}
                    T.Add(f, lua.table_from(rec), cell_lua, 10 * s + 1 + i, "c1", 45, scope)
            T.Add(f, lua.table_from({"kind": "kill", "k": 1, "npc": 9, "group": 0, "map": 7, "x": 500, "y": 500}), cell_lua, 30, "c1", 45, "b")
            out.append(len(f.livesOf[9]))
        check(out == [1, 2], "13 GUID %d: lives of one GUID in two UI sessions: %s (named, unnamed), not 1 and 2" % (run, out))


def questions(lua, M, G, Rec, T, rnd, run, check):
    """8 and 9: a cell's questions against the rules stated again here, from random records and a
    random database (or none)."""
    MAP = 7
    w, h = rnd.uniform(60, 400), rnd.uniform(60, 400)
    m = G.Map(w, h)
    cols, rows = int(m.cols), int(m.rows)
    cells = cols * rows
    S = G.CELL

    def cell_of(x, y):
        # as Lua's floor of the quotient: Python's // on floats can differ from it at a cell's edge
        col = min(cols - 1, math.floor(x / 1000 * w / S))
        row = min(rows - 1, math.floor(y / 1000 * h / S))
        return row * cols + col

    cell_lua = lua.eval("function(m, G) return function(map, x, y) if map ~= 7 then return nil end "
                        "return G.Cell(m, x / 1000 * m.w, y / 1000 * m.h) end end")(m, G)
    T.TRIALS = 3
    npcs, objs, quests = list(range(1, 9)), list(range(101, 105)), list(range(1, 10))
    # two characters of the install; the first is the one playing now
    chars = {}
    for c in ("c1", "c2"):
        chars[c] = {"class": rnd.choice([1, 11]), "race": rnd.choice([1, 2, 95]), "faction": rnd.choice(["Alliance", "Horde"])}
    # sessions, each its header then its records: session s's header at time 100 * s + 1,
    # its record i written i seconds after
    sessions = []
    kills = {}
    for s in range(rnd.randint(1, 3)):
        c = rnd.choice(["c1", "c1", "c2"])
        head = dict(chars[c], kind="session", time=100 * s + 1, schema=SCHEMA, character=c, level=rnd.randint(1, 12),
                    prof={182: rnd.randint(1, 3)} if rnd.random() < 0.5 else {}, nameplateMaxDistance=None)
        recs = []
        for _ in range(rnd.randint(0, 30)):
            r = record(rnd, rnd.choice([MAP, MAP, MAP, 8]), rnd.choice(npcs), rnd.choice(objs), quests)
            if r["kind"] == "kill":
                r["k"] = len(kills) + 1
                kills[r["k"]] = r
            if r["kind"] == "corpse":
                if not kills:
                    continue
                r["k"] = rnd.choice(list(kills))
                r["npc"] = kills[r["k"]]["npc"]
            recs.append(r)
        sessions.append((head, recs))
    # the plates' reach of the sessions
    reach = rnd.choice([0, 30, 45, 60])
    for head, _ in sessions:
        head["nameplateMaxDistance"] = str(reach)
    recs = [r for _, rs in sessions for r in rs]
    times = [head["time"] + 1 + i for head, rs in sessions for i in range(len(rs))]
    whose = [head["character"] for head, rs in sessions for _ in rs]
    now = 100 * len(sessions) + 50
    db = rnd.random() < 0.6
    npc_info, obj_info = {}, {}
    quest_info, starts, ends = {}, {}, {}
    if db:
        for q in quests:
            if rnd.random() < 0.85:
                quest_info[q] = random_quest(rnd, q, quests)
                for t in (starts, ends):
                    for n in rnd.sample(npcs, rnd.choice([0, 1, 1, 2])):
                        t.setdefault(n, []).append(q)
        for n in npcs:
            if rnd.random() < 0.8:
                i = {k: True for k in ("vendor", "trainer") if rnd.random() < 0.3}
                if n in starts or n in ends:
                    i["quest"] = True
                if rnd.random() < 0.3:
                    i["faction"] = rnd.choice(["A", "H", "AH"])
                if i.get("trainer") and rnd.random() < 0.4:
                    i["class"] = rnd.choice(["DRUID", "MAGE"])
                if i.get("vendor") and rnd.random() < 0.3:
                    i["after"] = rnd.randint(1, 4)
                npc_info[n] = i
        for o in objs:
            if rnd.random() < 0.8:
                obj_info[o] = {"gather": rnd.choice([182, 186, 356])} if rnd.random() < 0.3 else {}
    # the database's spawn points of each creature on the map (yards): some by where its nameplate
    # was seen from, within or just past the reach, some anywhere
    spawns = {}
    if db:
        for n in npcs:
            pts = [(r["x"] / 1000 * w, r["y"] / 1000 * h) for r in recs if r["kind"] == "unit" and r["npc"] == n and r["map"] == MAP]
            for _ in range(rnd.choice([0, 1, 1, 2, 3])):
                if pts and rnd.random() < 0.7:
                    px, py = rnd.choice(pts)
                    a, d = rnd.uniform(0, 2 * math.pi), rnd.uniform(0, 1.3 * max(reach, 1))
                    x, y = min(w, max(0, px + d * math.cos(a))), min(h, max(0, py + d * math.sin(a)))
                else:
                    x, y = rnd.uniform(0, w), rnd.uniform(0, h)
                spawns.setdefault(n, []).append((x, y))
    spawns_lua = {n: lua.table_from([lua.table_from({"x": x, "y": y}) for x, y in l]) for n, l in spawns.items()}
    who = {"faction": rnd.choice(["A", "H"]), "class": rnd.choice(["DRUID", "MAGE"]), "flagged": set(rnd.sample(range(1, 5), 2))}

    # 9: facts, live (each session's header as Harvest.On hands it over: numbers, its
    # professions a table) and read back (a chunk per session); T.Add's answer against a
    # change of them
    dump = lua.eval(DUMP)
    f = T.Facts()
    for head, rs in sessions:
        T.Add(f, to_lua(lua, head), cell_lua, head["time"], head["character"], reach)
        for i, r in enumerate(rs):
            before = dump(f)
            said = T.Add(f, to_lua(lua, r), cell_lua, head["time"] + 1 + i, head["character"], reach)
            check(bool(said) == (dump(f) != before), "run %d: T.Add said %s for %s" % (run, said, r))
    back = T.Facts()
    for head, rs in sessions:
        text = "\n".join([M.Line(to_lua(lua, head), 0)] + [M.Line(to_lua(lua, r), 1 + i) for i, r in enumerate(rs)])
        chunk = {}

        def each(r, t, chunk=chunk):
            if r["kind"] == "session":
                chunk["character"] = r["character"]
            T.Add(back, r, cell_lua, t, chunk.get("character"), reach)
        Rec.Read(text, each)
    check(dump(f) == dump(back), "run %d: the facts read back differ" % run)

    # the rules again
    def cells_of(kinds, key):
        out = {}
        for r in recs:
            if r["kind"] in kinds and r.get("map") == MAP and (key(r) is not None):
                out.setdefault(key(r), set()).add(cell_of(r["x"], r["y"]))
        return out
    npc_key = lambda r: r.get("npc") if r["kind"] in ("vendor", "trainer") else (r["id"] if r.get("src") == "npc" else None)
    # each sighting's bound on where its creature stood (no record here names a life): lo to hi
    # yards from where the player stood; a vignette the creature's own spot
    window = T.NEAR[2][2]
    bounds = {}
    for r in recs:
        if r.get("map") != MAP:
            continue
        n, b = npc_key(r), None
        if r["kind"] == "unit":
            n, hi = r["npc"], reach + T.PLATE if r["via"] == "plate" and reach > 0 else math.inf
            b = (0, hi) if hi < math.inf else None
        elif r["kind"] in ("dialog", "vendor", "trainer") and n is not None:
            b = (0, window)
        elif r["kind"] == "vignette" and n is not None:
            b = (0, 0)
        if b and (n, r["x"], r["y"], b) not in bounds.setdefault(n, []):
            bounds[n].append((n, r["x"], r["y"], b))
    # each creature's places: (x, y, r) yards, its one spawn inside a bound when there is one,
    # a place holding a smaller one left out
    places = {}
    for n, l in bounds.items():
        got = []
        for _, x, y, (lo, hi) in l:
            px, py = x / 1000 * w, y / 1000 * h
            e = 0
            if x == int(x) and y == int(y):
                # a place in whole thousandths was rounded by up to half of one each way
                e = math.sqrt(w * w + h * h) / 2000
                lo, hi = max(0, lo - e), hi + e
            p = (px, py, hi, e)
            if hi > 0:
                inside = [(sx, sy) for sx, sy in spawns.get(n, []) if lo <= math.hypot(sx - px, sy - py) <= hi]
                if len(inside) == 1:
                    p = (inside[0][0], inside[0][1], 0, e)
            got.append(p)
        kept = []
        for i, a in enumerate(got):
            if not any(i != j and math.hypot(a[0] - b[0], a[1] - b[1]) + b[2] <= a[2] + 1e-9
                       and (math.hypot(a[0] - b[0], a[1] - b[1]) + a[2] > b[2] + 1e-9 or j < i) for j, b in enumerate(got)):
                kept.append(a)
        places[n] = kept

    def under(x, y, r):
        """The cells a place overlaps."""
        if r == 0:
            if not (0 <= x <= w and 0 <= y <= h):
                return set()
            return {min(rows - 1, math.floor(y / S)) * cols + min(cols - 1, math.floor(x / S))}
        out = set()
        for row in range(rows):
            for col in range(cols):
                nx = max(col * S, min(x, min((col + 1) * S, w)))
                ny = max(row * S, min(y, min((row + 1) * S, h)))
                if (nx - x) ** 2 + (ny - y) ** 2 <= r * r:
                    out.add(row * cols + col)
        return out
    killed = {r["npc"] for r in recs if r["kind"] == "kill"}
    opened_obj, opened = {}, {}
    for r, t in zip(recs, times):
        if r["kind"] in ("dialog", "loot", "vignette") and r.get("src") == "object" and r["map"] == MAP:
            opened_obj.setdefault(r["id"], {}).setdefault(cell_of(r["x"], r["y"]), t)
        if r["kind"] in ("dialog", "vendor", "trainer", "handin", "offer") and npc_key(r) is not None:
            opened.setdefault(npc_key(r), t)
    gathered = {}
    for r in recs:
        if r["kind"] == "loot" and r["src"] == "object" and r["window"] in ("herb", "mine"):
            gathered[r["id"]] = {"herb": 182, "mine": 186}[r["window"]]
    friendly = {r["npc"] for r in recs if r["kind"] == "unit" and r["reaction"] >= 5}
    attackable = {r["npc"] for r in recs if r["kind"] == "unit" and r.get("attack")}
    quest_role = {r["id"] for r in recs if r["src" if "src" in r else "kind"] == "npc" and
                  (r["kind"] == "handin" or (r["kind"] == "dialog" and r["what"] == "quest")
                   or (r["kind"] == "offer" and r["rows"]))}
    lists = {"vendor": {}, "trainer": {}}
    offers = {}
    for r, t in zip(recs, times):
        if r["kind"] in lists:
            whole = r["hid"] is None and (r["kind"] == "vendor" or r["filtered"] is False)
            if whole:
                lists[r["kind"]][r["npc"]] = (len(r["rows"]), t)
            else:
                lists[r["kind"]].setdefault(r["npc"], None)
    result = {}
    for r in recs:
        if r["kind"] == "corpse":
            result[r["k"]] = r["result"]
    resolved = {}
    for k, r in kills.items():
        if r["group"] == 0 and result.get(k) in ("lootable", "empty"):
            resolved[r["npc"]] = resolved.get(r["npc"], 0) + 1

    # the characters' states, from the records in time order (the rules again, independently)
    hist = {}
    for head, _ in sessions:
        hist.setdefault(head["character"], {"base": None, "turned": {}, "levels": [], "logs": [], "profs": [],
                                            "class": head["class"], "race": head["race"],
                                            "side": {"Alliance": "A", "Horde": "H"}[head["faction"]]})
    for head, rs in sessions:
        ch = hist[head["character"]]
        ch["levels"].append((head["time"], head["level"]))
        ch["profs"].append((head["time"], dict(head["prof"])))
        for i, r in enumerate(rs):
            t = head["time"] + 1 + i
            if r["kind"] == "level":
                ch["levels"].append((t, r["level"]))
            elif r["kind"] == "skill":
                ch["profs"].append((t, {**ch["profs"][-1][1], r["line"]: r["rank"]}))
            elif r["kind"] == "log":
                ch["logs"].append((t, {row["quest"]: row["state"] for row in r["rows"]}))
            elif r["kind"] == "done":
                if r["base"]:
                    ch["base"] = t if ch["base"] is None else min(ch["base"], t)
                for key, into in (("add", True), ("drop", False)):
                    for q in (r.get(key) or "").split(",") if r.get(key) else []:
                        ch["turned"].setdefault(int(q), []).append((t, into))

    def latest(entries, t):
        best = None
        for e in entries:
            if e[0] <= t and (best is None or e[0] >= best[0]):
                best = e
        return best

    def state(c, t):
        ch = hist.get(c)
        if not ch or ch["base"] is None or ch["base"] > t or latest(ch["levels"], t) is None:
            return None
        def last(q):
            return latest(ch["turned"].get(q, []), t)
        return {"past": lambda q: bool(last(q) and last(q)[1]), "since": lambda q: last(q)[0] if last(q) and last(q)[1] else None,
                "log": (latest(ch["logs"], t) or (0, {}))[1], "level": latest(ch["levels"], t)[1], "class": ch["class"],
                "race": ch["race"], "side": ch["side"], "prof": (latest(ch["profs"], t) or (0, {}))[1], "ch": ch}

    def possible(c, s, q):
        """The availability rule, stated again: (what the quest is for the character, the reasons)."""
        c = c or {}
        why = []
        if c.get("side") and c["side"] != s["side"]:
            why.append(("side",))
        if c.get("races") and s["race"] not in c["races"]:
            why.append(("race",))
        if c.get("classes") and s["class"] not in c["classes"]:
            why.append(("class",))
        why += [("closedBy", p) for p in c.get("closedBy") or [] if s["past"](p) or p in s["log"]]
        if why:
            return "closed", why
        if q in s["log"]:
            return ("ready" if s["log"][q] == "ready" else "held"), why
        if s["past"](q) and not c.get("repeatable"):
            return "past", why
        if c.get("min") and s["level"] < c["min"]:
            why.append(("level", c["min"]))
        why += [("all", p) for p in c.get("all") or [] if not s["past"](p)]
        if c.get("any") and not any(s["past"](p) for p in c["any"]):
            why.append(("any", c["any"]))
        if c.get("parent") and c["parent"] not in s["log"]:
            why.append(("parent", c["parent"]))
        if c.get("skill") and not s["prof"].get(c["skill"], 0) >= (c.get("rank") or 1):
            why.append(("skill", c["skill"], c.get("rank") or 1))
        return ("before" if why else "open"), why

    def name(q):
        c = quest_info.get(q) if db else None
        return (c and c.get("title")) or "quest %d" % q

    def names(qs):
        return ", ".join(name(q) for q in qs)

    def words(w):
        if w[0] == "level":
            return "level %d" % w[1]
        if w[0] == "all":
            return "after " + name(w[1])
        if w[0] == "any":
            return "after one of " + names(w[1])
        if w[0] == "parent":
            return "with %s in the log" % name(w[1])
        if w[0] == "skill":
            return "skill line %d at %d" % (w[1], w[2])
        if w[0] == "closedBy":
            return "closed by taking " + name(w[1])
        return "another %s's" % w[0]

    # every window of a giver showing quests, with its time and character
    windows = {}
    handins = {}
    for r, t, c in zip(recs, times, whose):
        if r["kind"] == "offer" and r["src"] == "npc":
            windows.setdefault(r["id"], []).append({"time": t, "character": c, "rows": {row["quest"]: row["state"] for row in r["rows"]},
                                                    "whole": r["window"] in ("gossip", "greeting") and r["hid"] is None})
        if r["kind"] == "handin" and r["src"] == "npc":
            handins.setdefault(r["id"], {}).setdefault(r["quest"], t)
    current = state("c1", now)

    def gives(n):
        """A giver's quest questions and visits, stated again."""
        ws = windows.get(n, [])
        whole = [l for l in ws if l["whole"]]
        st = starts.get(n, []) if db else []
        shown = {q for l in ws for q, v in l["rows"].items() if v == "offer"}
        g = {"whole": whole, "visits": [], "possible": [], "questions": []}
        absent, reads, when, odd, cover = {}, {}, {}, {}, {}
        for l in whole:
            s = state(l["character"], l["time"])
            listed = ", ".join(name(q) + ("" if l["rows"][q] == "offer" else " (%s)" % l["rows"][q]) for q in sorted(l["rows"]))
            ok = []
            if s:
                for q in st:
                    if possible(quest_info.get(q), s, q)[0] == "open":
                        ok.append(q)
                        cover[q] = l["time"]
                        reads[q] = reads.get(q, 0) + 1
                        if q not in l["rows"]:
                            absent[q] = absent.get(q, 0) + 1
                            when[q] = max(when.get(q, 0), l["time"])
            visit = {"when": l["time"], "mine": l["character"] == "c1", "listed": listed}
            if s:
                visit.update(level=s["level"], turned=sum(1 for q in s["ch"]["turned"] if s["past"](q)))
                if db:
                    visit["possible"] = names(ok)
            g["visits"].append(tuple(sorted(visit.items())))
        g["visits"] = tuple(g["visits"])
        if db:
            for l in ws:
                for q, v in l["rows"].items():
                    if v != "offer":
                        continue
                    c, s, o = quest_info.get(q), state(l["character"], l["time"]), None
                    if not c:
                        o = "though the database does not know it"
                    elif q not in st:
                        o = "though the database names other givers"
                    elif s:
                        p, why = possible(c, s, q)
                        if p == "past":
                            o = "after it was turned in, though the database does not call it repeatable"
                        elif p in ("held", "ready"):
                            o = "while it was in the log"
                        elif p != "open":
                            o = "though the database says " + ", ".join(words(x) for x in why)
                    if o:
                        odd.setdefault(q, set()).add(o)
                        when[q] = max(when.get(q, 0), l["time"])
        for q in set(absent) | set(odd):
            parts = []
            if absent.get(q):
                parts.append("not in its list on %d of %d reads while possible by the database" % (absent[q], reads[q]))
            parts += ["offered " + o for o in sorted(odd.get(q, ()))]
            g["questions"].append({"kind": "quest", "key": "quest:%d:%d" % (n, q), "ask": "whether it offers " + name(q),
                                   "why": "what the database says against what its window showed; each is kept, neither called wrong",
                                   "answer": "; ".join(parts), "when": when[q]})
        if current:
            uncovered = []
            for q in st:
                if q not in shown and possible(quest_info.get(q), current, q)[0] == "open":
                    g["possible"].append(q)
                    if q not in cover:
                        uncovered.append(q)
            last = whole[-1] if whole else None
            if last and g["possible"]:
                if uncovered:
                    phrases = []
                    ch = hist["c1"]
                    for u in uncovered:
                        c = quest_info[u]
                        for p in c.get("all") or []:
                            t = current["since"](p)
                            if t and t > last["time"]:
                                phrases.append("turned in " + name(p))
                        since = [(current["since"](p), i, p) for i, p in enumerate(c.get("any") or []) if current["since"](p)]
                        if since and min(since)[0] > last["time"]:
                            phrases.append("turned in " + name(min(since)[2]))
                        if c.get("min"):
                            t = min((e[0] for e in ch["levels"] if e[0] <= now and e[1] >= c["min"]), default=None)
                            if t and t > last["time"]:
                                phrases.append("reached level %d" % c["min"])
                    phrases = list(dict.fromkeys(phrases))
                    g["questions"].append({"kind": "now", "key": "now:%d" % n,
                                           "ask": "what it offers now that you have " + " and ".join(phrases) if phrases else "what it offers now",
                                           "why": "possible for you now by the database, never seen in its list, and no list of it read while possible: "
                                           + names(uncovered),
                                           "how": "its quest list read (gossip or greeting), every quest's ID: whatever it shows"})
                else:
                    g["questions"].append({"kind": "now", "key": "now:%d" % n, "ask": "what it offers now",
                                           "why": "possible for you now by the database: " + names(g["possible"]),
                                           "answer": "its list read while each was possible", "when": max(cover[q] for q in g["possible"])})
            takes = {}
            for q in (ends.get(n, []) if db else []):
                takes[q] = "the database says it takes it"
            for l in ws:
                for q, v in l["rows"].items():
                    if v != "offer":
                        takes.setdefault(q, "its list showed it in the log")
            for q, frm in takes.items():
                if current["log"].get(q) != "ready":
                    continue
                hq = {"kind": "handin", "key": "handin:%d:%d" % (n, q), "ask": "what its hand-in window of %s shows" % name(q),
                      "why": "%s is ready in your log; %s" % (name(q), frm)}
                ready = [l for l in ws if l["rows"].get(q) == "ready"]
                read = [l for l in whole if state(l["character"], l["time"]) and state(l["character"], l["time"])["log"].get(q) == "ready"]
                if q in handins.get(n, {}):
                    hq.update(answer="its reward window opened", when=handins[n][q])
                elif ready:
                    hq.update(answer="shown ready in its list", when=ready[-1]["time"])
                elif read:
                    l = read[-1]
                    hq.update(answer="its list read while it was ready in the log showed it %s" % l["rows"][q] if q in l["rows"]
                              else "not in its list read while it was ready in the log", when=l["time"])
                else:
                    hq["how"] = "speaking to it with %s ready: its reward window shows, nothing chosen" % name(q)
                g["questions"].append(hq)
        return g

    want = {}

    def add(cell, key, kind, ident, answer, when, extra=None):
        want.setdefault(cell, set()).add((key, kind, ident, answer is None, answer, when, extra))

    def listed(cell, key, kind, n, state, words):
        if state:
            add(cell, key, kind, n, words % state[0], state[1])
        else:
            add(cell, key, kind, n, None, None)

    def npc(cell, n):
        info = npc_info.get(n)
        if info and info.get("faction") and who["faction"] not in info["faction"]:
            return
        vendor = (info or {}).get("vendor") or n in lists["vendor"]
        trainer = (info or {}).get("trainer") or n in lists["trainer"]
        quest = (info or {}).get("quest") or n in quest_role
        locked = info and info.get("after") and n not in lists["vendor"] and info["after"] not in who["flagged"]
        if vendor and not locked:
            listed(cell, "sells:%d" % n, "sells", n, lists["vendor"].get(n), "sells %d items")
        if trainer and not (info and info.get("class") and info["class"] != who["class"]):
            listed(cell, "teaches:%d" % n, "teaches", n, lists["trainer"].get(n), "lists %d services")
        if quest:
            g = gives(n)
            last = g["whole"][-1] if g["whole"] else None
            why = "it gives or takes quests" if n in quest_role else "listed as giving or taking quests"
            if not last and g["possible"]:
                why += "; possible for you now by the database: " + names(g["possible"])
            add(cell, "offers:%d" % n, "offers", n, last and "listed %d quests" % len(last["rows"]), last and last["time"],
                (why, g["visits"]))
            for q in g["questions"]:
                add(cell, q["key"], q["kind"], n, q.get("answer"), q.get("when"), (q["ask"], q["why"], q.get("how")))
        if not (vendor or trainer or quest) and info is None and n in friendly:
            add(cell, "window:%d" % n, "window", n, "a window of it opened" if n in opened else None, opened.get(n))
        if n in attackable or n in killed:
            have = resolved.get(n, 0)
            add(cell, "drops:%d" % n, "drops", n, "known from %d resolved corpses" % have if have >= 3 else None, None, have)

    # where each stands: a place no wider than a window's reach (T.SPOT, plus the record's own
    # rounding) a spot, the spots that overlap one spot (the tightest: least radius, then x, then
    # y), a wider place an area; its questions in every cell a spot or area of it overlaps
    things_want = set()
    for n, ps in places.items():
        ps = sorted(ps, key=lambda p: (p[2], p[0], p[1]))
        joined = set()

        def spot(a):
            return a[2] <= T.SPOT + a[3]
        for i, a in enumerate(ps):
            if spot(a) and i not in joined:
                joined.add(i)
                group = [a]
                for g in group:
                    for j, b in enumerate(ps):
                        if j not in joined and spot(b) and math.hypot(g[0] - b[0], g[1] - b[1]) <= g[2] + b[2]:
                            joined.add(j)
                            group.append(b)
                things_want.add((n, "spot", round(a[0], 6), round(a[1], 6), round(a[2], 6)))
            elif not spot(a):
                things_want.add((n, "area", round(a[0], 6), round(a[1], 6), round(a[2], 6)))
            else:
                continue
            for c in under(*a[:3]):
                npc(c, n)
    asking = {t[2] for ts in want.values() for t in ts if t[1] not in ("object", "node")}
    for o, cs in opened_obj.items():
        for c, when in cs.items():
            node = obj_info.get(o, {}).get("gather") or gathered.get(o)
            kind = "node" if node else "object"
            add(c, "%s:%d:%d" % (kind, o, c), kind, o, "opened from this cell", when, node)

    def asked(facts, at):
        """T.Map's questions at time at, as the tuples the rules above make, by cell."""
        lua_who = lua.table_from({"faction": who["faction"], "class": who["class"],
                                  "flagged": lambda q: q in who["flagged"], "character": "c1", "now": at})
        known = lua.table_from({"npc": lambda n: to_lua(lua, npc_info.get(n)), "object": lambda o: to_lua(lua, obj_info.get(o)),
                                "quest": lambda q: to_lua(lua, quest_info.get(q)), "starts": lambda n: to_lua(lua, starts.get(n)),
                                "ends": lambda n: to_lua(lua, ends.get(n)),
                                "spawns": lambda n: spawns_lua.get(n)}) if db else None
        got, things = T.Map(facts, MAP, m, known, lua_who)
        have = {}
        for c, l in got.items():
            lst = [{k: plain(v) for k, v in q.items()} for q in l.values()]
            order = [(not q.get("open"), T.ORDER[q["kind"]], q.get("npc") or q.get("object"), q["key"]) for q in lst]
            check(order == sorted(order), "run %d: cell %d's questions out of order %s" % (run, c, order))
            keys = [q["key"] for q in lst]
            check(len(keys) == len(set(keys)), "run %d: cell %d lists a question twice (one row per creature): %s" % (run, c, keys))
            have[int(c)] = {(q["key"], q["kind"], q.get("npc") or q.get("object"), bool(q.get("open")), q.get("answer"), q.get("when"),
                             extra(q)) for q in lst}
            for q in lst:
                check(q.get("ask") and q.get("why") and (q.get("how") if q.get("open") else q.get("answer")) and
                      not (q.get("open") and q.get("answer")),
                      "run %d: a question says not what it asks, why, or what would answer it or what did: %s" % (run, q))
                check(not {"done", "complete", "blocks", "finish"} & set(q), "run %d: a question carries a completion: %s" % (run, q))
        # where each creature stands: its things, as the rules say
        got_things = {(int(t.npc), t.kind, round(t.x, 6), round(t.y, 6), round(t.r, 6)) for t in things.values()}
        want_things = {k for k in things_want if k[0] in asking}
        check(got_things == want_things, "run %d: things %s, the rules say %s" % (
            run, sorted(got_things - want_things), sorted(want_things - got_things)))
        return have

    def extra(q):
        if q["kind"] in ("object", "node"):
            return q.get("gather")
        if q["kind"] == "offers":
            return (q["why"], tuple(tuple(sorted(v.items())) for v in q.get("visits") or []))
        if q["kind"] in ("now", "handin", "quest"):
            return (q["ask"], q["why"], q.get("how"))
        return q.get("have")

    have = asked(f, now)
    check(have == want, "run %d (database %s): questions %s, the rules say %s" % (
        run, db, sorted((c, sorted(map(str, ts))) for c, ts in have.items() if ts != want.get(c)),
        sorted((c, sorted(map(str, ts))) for c, ts in want.items() if ts != have.get(c))))
    if not db:
        check(not any(t[1] in ("now", "quest") for ts in have.values() for t in ts),
              "run %d: with no database something is expected" % run)

    # 14: a record changes only what T.Touched says it touched (Questions.lua makes only that
    # again): each creature's part (T.Creature) and the objects' (T.Objects), before and after
    # a record, differ only in the touched one (a character's state: the quest givers')
    lua_who = lua.table_from({"faction": who["faction"], "class": who["class"],
                              "flagged": lambda q: q in who["flagged"], "character": "c1", "now": now})
    known = lua.table_from({"npc": lambda n: to_lua(lua, npc_info.get(n)), "object": lambda o: to_lua(lua, obj_info.get(o)),
                            "quest": lambda q: to_lua(lua, quest_info.get(q)), "starts": lambda n: to_lua(lua, starts.get(n)),
                            "ends": lambda n: to_lua(lua, ends.get(n)),
                            "spawns": lambda n: spawns_lua.get(n)}) if db else None

    def parts(facts):
        ctx = T.Context(facts, MAP, m, known, lua_who)
        out = {}
        for key in list(T.Creatures(facts, MAP).keys()) + ["objects"]:
            part, ts = (T.Objects(ctx), None) if key == "objects" else T.Creature(ctx, key)
            got = frozenset((int(c), q.key, q.kind, bool(q.open), q.answer, q.when, extra({k: plain(v) for k, v in q.items()}))
                            for c, l in part.items() for q in l.values())
            got |= frozenset((t.key, t.kind, t.x, t.y, t.r) for t in (ts.values() if ts else ()))
            if got:
                out[key] = got
        return out
    g = T.Facts()
    flat = []
    for head, rs in sessions:
        flat.append((head, head["time"], head["character"]))
        flat.extend((r, head["time"] + 1 + i, head["character"]) for i, r in enumerate(rs))
    probes = set(rnd.sample(range(len(flat)), min(4, len(flat))))
    for i, (r, t, ch) in enumerate(flat):
        if i not in probes:
            T.Add(g, to_lua(lua, r), cell_lua, t, ch, reach)
            continue
        before = parts(g)
        rec = to_lua(lua, r)
        if not T.Add(g, rec, cell_lua, t, ch, reach):
            check(parts(g) == before, "run %d: T.Add said nothing changed, yet the questions did, for %s" % (run, r))
            continue
        told = T.Touched(g, rec)
        what, ident = told if isinstance(told, tuple) else (told, None)
        after = parts(g)
        moved = {k for k in set(before) | set(after) if before.get(k) != after.get(k)}
        if what == "npc":
            allowed = {ident}
        elif what == "objects":
            allowed = {"objects"}
        elif what == "chars":
            ctx = T.Context(g, MAP, m, known, lua_who)
            allowed = {k for k in moved if k != "objects" and ctx.reads(k)}
        else:
            allowed = set()
        check(moved <= allowed, "run %d: %s touched %s %s, yet %s changed" % (run, r, what, ident, sorted(map(str, moved - allowed))))
    # 11: one whole list of a giver read now closes every quest question of it, whatever it
    # shows (T2: one sitting, nothing accepted, turned in or spent)
    givers = {t[2] for ts in have.values() for t in ts if t[1] == "offers"}
    if givers and "c1" in hist:
        n = rnd.choice(sorted(givers))
        visit = {"kind": "offer", "src": "npc", "id": n, "window": rnd.choice(["gossip", "greeting"]),
                 "rows": [{"quest": q, "state": rnd.choice(["offer", "active", "ready"])} for q in sorted(rnd.sample(quests, rnd.randint(0, 3)))]}
        T.Add(f, to_lua(lua, visit), cell_lua, now, "c1")
        after = asked(f, now)
        still = [t for ts in after.values() for t in ts if t[2] == n and t[3] and t[1] in ("offers", "now", "handin")]
        check(not still, "run %d: a list of %d read now leaves %s open" % (run, n, still))


if __name__ == "__main__":
    main()
