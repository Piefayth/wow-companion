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
  5. Runs (the fog) covers each unseen cell of a row's columns in view once, and no seen one
  7. Visit calls a seen cell whole (missing nothing) exactly when friendly and enemy nameplates
     showed and reached all of it, else names each lack
  6. Tiles covers every cell with the walking maps' tiles, and Ground puts a cell in ground,
     water or missed exactly when a tile cell of that value overlaps it, and in levels exactly
     when a ground or water one whose surfaces lie more than the level apart does; Kind calls
     a cell ground over water over unreachable over none
For random records of what Harvest saw and a random database of spawns (or none):
  8. a cell's questions are exactly those an independent statement of the rules gives (plan.md
     6.1: is the database's creature here, what a vendor sells, a trainer teaches, a giver
     offers, whether an unknown friendly creature has a window, whether an object stands or a
     gathering node spawns here, what a creature drops; T4 the character's side, class and
     unlocked vendors), each answered exactly when Harvest's records answer it, with what they
     said and when, in T.Before's order (open first); a question carries no completion of any
     kind; with no database every question is of what Harvest saw, and Sources.lua with no
     Polestar answers nothing (no ground, no reach)
  9. T.Add says a change exactly when the facts changed, and the facts from the records as
     Harvest hands them over equal those from the same records written and read back
  10. no file of the addon but Sources.lua names Polestar, and none says a cell or a question
     is complete, done or finished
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
        head = {"kind": "session", "time": 5, "schema": 5, "nameplateShowFriendlyNpcs": friendly, "nameplateMaxDistance": distance}
        dts = sorted(rnd.randint(0, 900) for _ in recs)
        text = "\n".join([M.Line(to_lua(lua, head), 0)] + [M.Line(to_lua(lua, r), dt) for r, dt in zip(recs, dts)])
        lines = []
        Rec.Read(text, lambda r, t: lines.append((plain(r), t)))
        want = [(dict(head), 5)] + [({k: v for k, v in r.items() if v is not None}, 5 + dt) for r, dt in zip(recs, dts)]
        check(lines == want, "run %d: Records read %s, wrote %s" % (run, lines, want))
        parts, read, stops = [], Rec.Reader(text), [0]
        while not read(lambda r, t: parts.append((plain(r), t)), lambda: rnd.random() < 0.5 and not stops.append(1)):
            pass
        check(parts == want, "run %d: Records read in %d parts %s" % (run, len(stops), parts))
        old = []
        Rec.Read("0 session time=7\n3 unit plate 3242 12 normal 2 - 1413 501 499\n4 can 1 4 1 1", lambda r, t: old.append((plain(r), t)))
        check(old == [({"kind": "session", "time": 7}, 7), ({"kind": "unit", "via": "plate", "npc": 3242, "level": 12, "class": "normal",
               "reaction": 2, "map": 1413, "x": 501, "y": 499}, 10)], "run %d: an old schema's line read as %s" % (run, old))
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
        # 7: a seen cell is whole (missing 0) exactly when friendly and enemy plates showed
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
        G.Ground(m, top, left, bytes(values), x0, y0, cs, C, bytes(spreads), level, into)
        got = {k: {int(c) for c in into[k].keys()} for k in sets}
        want = {k: set() for k in sets}
        for i in range(C):
            for j in range(C):
                v = values[i * C + j]
                if not v:
                    continue
                v0, v1 = top - x0 - (i + 1) * cs, top - x0 - i * cs
                u0, u1 = left - y0 - (j + 1) * cs, left - y0 - j * cs
                # every cell within a cell's side of the ground cell, each tested exactly
                for row in range(max(0, int(v0 // S) - 1), min(rows, int(v1 // S) + 2)):
                    for col in range(max(0, int(u0 // S) - 1), min(cols, int(u1 // S) + 2)):
                        bx0, by0, bx1, by1 = box(row * cols + col)
                        if bx0 < u1 and u0 < bx1 and by0 < v1 and v0 < by1:
                            want[sets[v - 1]].add(row * cols + col)
                            if v != 3 and spreads[i * C + j] > level:
                                want["levels"].add(row * cols + col)
        for k in sets:
            check(got[k] == want[k], "run %d: %s in %s, overlapped %s" % (run, k, sorted(got[k] - want[k])[:5], sorted(want[k] - got[k])[:5]))
        for c in range(cols * rows):
            kind = G.Kind(into, c)
            want_kind = ("ground" if c in want["ground"] else "water" if c in want["water"]
                         else "unreachable" if c in want["missed"] else "none")
            check(kind == want_kind, "run %d: cell %d is %s, want %s" % (run, c, kind, want_kind))
    for run in range(runs):
        if len(problems) > 10:
            break
        questions(lua, M, G, Rec, Rules, random.Random(rnd.randrange(1 << 30)), run, check)
    # 8: the adapter with no Polestar answers nothing
    lua.execute("issecretvalue = nil Polestar = nil Polestar_NavEngine = nil")
    S = lua.execute(open(os.path.join(ADDON, "Sources.lua"), encoding="utf-8").read() + "\nreturn HarvestChecklist.Sources")
    check(S.State() == "absent" and len(S.Spawns(1, 100, 100)) == 0 and S.Npc(1) is None and S.Object(1) is None
          and not S.HasGround() and S.Ground(1, 0, 0) is None and S.Reach(1, lua.table()) is None,
          "Sources answers without Polestar")
    # 10: Polestar is named only by the adapter, and no text of the addon calls anything
    # complete, done or finished
    for path in glob.glob(os.path.join(ADDON, "*.lua")) + glob.glob(os.path.join(ADDON, "*.toc")):
        name = os.path.basename(path)
        text = open(path, encoding="utf-8").read()
        if name != "Sources.lua":
            check("Polestar" not in text, "%s names Polestar" % name)
        words = text if name.endswith(".toc") else " ".join(literals(text))
        for m in FINISHED.finditer(words):
            check(False, "%s says %r" % (name, m.group(0)))
    for p in problems:
        print("FAIL", p)
    print("%d runs, seed %d: %s" % (runs, seed, "ok" if not problems else "%d problems" % len(problems)))
    sys.exit(1 if problems else 0)


WHAT = ["merchant", "gossip", "quest"]
# the words a cell or a question must never be called
FINISHED = re.compile(r"\b(complete|completed|done|finished)\b", re.I)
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


def record(rnd, mp, npc, obj):
    """A random record of a kind the tasks read, as Harvest makes it (Model.lua's FIELDS)."""
    x, y = rnd.randint(0, 1000), rnd.randint(0, 1000)
    kind = rnd.choice(["unit", "unit", "dialog", "dialog", "vendor", "trainer", "handin", "offer", "loot", "vignette", "kill", "corpse", "at"])
    if kind == "unit":
        return {"kind": kind, "via": rnd.choice(["plate", "soft"]), "npc": npc, "level": 10, "class": "normal",
                "reaction": rnd.randint(1, 8), "map": mp, "x": x, "y": y, "dead": rnd.choice([True, False])}
    if kind == "dialog":
        src = rnd.choice(["npc", "npc", "object"])
        return {"kind": kind, "what": rnd.choice(WHAT), "src": src, "id": npc if src == "npc" else obj, "map": mp, "x": x, "y": y}
    if kind == "vendor":
        return {"kind": kind, "npc": npc, "map": mp, "x": x, "y": y, "hid": rnd.choice([None, 2]),
                "rows": [{"item": rnd.randint(1, 99), "price": 5, "stack": 1, "stock": rnd.choice([-1, -1, 0, 3]),
                          "usable": rnd.choice([True, False])} for _ in range(rnd.randint(0, 3))]}
    if kind == "trainer":
        return {"kind": kind, "npc": npc, "map": mp, "x": x, "y": y, "filtered": rnd.choice([True, False]),
                "hid": rnd.choice([None, None, 1]),
                "rows": [{"spell": rnd.randint(1, 99), "cost": 10, "level": 5, "state": "available"}]}
    if kind == "handin":
        src = rnd.choice(["npc", "object"])
        return {"kind": kind, "quest": rnd.randint(1, 9), "src": src, "id": npc if src == "npc" else obj}
    if kind == "offer":
        src = rnd.choice(["npc", "npc", "object"])
        return {"kind": kind, "src": src, "id": npc if src == "npc" else obj, "window": rnd.choice(["gossip", "greeting", "detail"]),
                "hid": rnd.choice([None, None, 1]),
                "rows": [{"quest": rnd.randint(1, 9), "state": rnd.choice(["offer", "active"])} for _ in range(rnd.randint(0, 2))]}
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
    npcs, objs = list(range(1, 9)), list(range(101, 105))
    recs = []
    kills = {}
    for _ in range(rnd.randint(0, 40)):
        r = record(rnd, rnd.choice([MAP, MAP, MAP, 8]), rnd.choice(npcs), rnd.choice(objs))
        if r["kind"] == "kill":
            r["k"] = len(kills) + 1
            kills[r["k"]] = r
        if r["kind"] == "corpse":
            if not kills:
                continue
            r["k"] = rnd.choice(list(kills))
            r["npc"] = kills[r["k"]]["npc"]
        recs.append(r)
    # the plates' reach of the session the records are in, and each record's time: the
    # session's header at time 1, record i written i seconds after
    reach = rnd.choice([0, 30, 45, 60])
    times = [1 + i for i in range(len(recs))]
    db = rnd.random() < 0.6
    npc_info, obj_info, spawns = {}, {}, []

    def spot(cell):
        row, col = divmod(cell, cols)
        return rnd.uniform(col * S, min((col + 1) * S, w)), rnd.uniform(row * S, min((row + 1) * S, h))
    if db:
        for n in npcs:
            if rnd.random() < 0.8:
                i = {k: True for k in ("vendor", "trainer", "quest", "service") if rnd.random() < 0.3}
                if rnd.random() < 0.3:
                    i["faction"] = rnd.choice(["A", "H", "AH"])
                if i.get("trainer") and rnd.random() < 0.4:
                    i["class"] = rnd.choice(["DRUID", "MAGE"])
                if i.get("vendor") and rnd.random() < 0.3:
                    i["after"] = rnd.randint(1, 4)
                npc_info[n] = i
                for _ in range(rnd.randint(0, 3)):
                    c = rnd.randrange(cells)
                    x, y = spot(c)
                    spawns.append({"kind": "npc", "id": n, "cell": c, "x": x, "y": y})
        for o in objs:
            if rnd.random() < 0.8:
                obj_info[o] = {k: True for k in ("treasure", "loot", "quest", "mailbox") if rnd.random() < 0.3}
                if rnd.random() < 0.3:
                    obj_info[o]["gather"] = rnd.choice([182, 186, 356])
                for _ in range(rnd.randint(0, 2)):
                    c = rnd.randrange(cells)
                    x, y = spot(c)
                    spawns.append({"kind": "object", "id": o, "cell": c, "x": x, "y": y})
    who = {"faction": rnd.choice(["A", "H"]), "class": rnd.choice(["DRUID", "MAGE"]), "flagged": set(rnd.sample(range(1, 5), 2))}

    # 9: facts, live and read back; T.Add's answer against a change of them
    dump = lua.eval(DUMP)
    f = T.Facts()
    for r, t in zip(recs, times):
        before = dump(f)
        said = T.Add(f, to_lua(lua, r), cell_lua, t, reach)
        check(bool(said) == (dump(f) != before), "run %d: T.Add said %s for %s" % (run, said, r))
    back = T.Facts()
    head = {"kind": "session", "time": 1, "schema": 6, "nameplateMaxDistance": str(reach)}
    text = "\n".join([M.Line(to_lua(lua, head), 0)] + [M.Line(to_lua(lua, r), i) for i, r in enumerate(recs)])
    Rec.Read(text, lambda r, t: T.Add(back, r, cell_lua, t, reach))
    check(dump(f) == dump(back), "run %d: the facts read back differ" % run)

    # the rules again
    def cells_of(kinds, key):
        out = {}
        for r in recs:
            if r["kind"] in kinds and r.get("map") == MAP and (key(r) is not None):
                out.setdefault(key(r), set()).add(cell_of(r["x"], r["y"]))
        return out
    npc_key = lambda r: r.get("npc") if r["kind"] in ("vendor", "trainer") else (r["id"] if r.get("src") == "npc" else None)
    at = cells_of({"dialog", "vendor", "trainer", "vignette"}, npc_key)
    seen = cells_of({"unit"}, lambda r: r["npc"])
    killed = cells_of({"kill"}, lambda r: r["npc"])
    opened_obj, opened, plates = {}, {}, {}
    for r, t in zip(recs, times):
        if r["kind"] in ("dialog", "loot", "vignette") and r.get("src") == "object" and r["map"] == MAP:
            opened_obj.setdefault(r["id"], {}).setdefault(cell_of(r["x"], r["y"]), t)
        if r["kind"] in ("dialog", "vendor", "trainer", "handin", "offer") and npc_key(r) is not None:
            opened.setdefault(npc_key(r), t)
        if r["kind"] == "unit" and r["via"] == "plate" and r["map"] == MAP and reach > 0:
            plates.setdefault(r["npc"], {}).setdefault((r["x"], r["y"]), t)
    gathered = {}
    for r in recs:
        if r["kind"] == "loot" and r["src"] == "object" and r["window"] in ("herb", "mine"):
            gathered[r["id"]] = {"herb": 182, "mine": 186}[r["window"]]
    friendly = {r["npc"] for r in recs if r["kind"] == "unit" and r["reaction"] >= 5}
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
        if r["kind"] == "offer" and r["src"] == "npc" and r["window"] != "detail" and r["hid"] is None:
            offers[r["id"]] = (len(r["rows"]), t)
    result = {}
    for r in recs:
        if r["kind"] == "corpse":
            result[r["k"]] = r["result"]
    resolved = {}
    for k, r in kills.items():
        if r["group"] == 0 and result.get(k) in ("lootable", "empty"):
            resolved[r["npc"]] = resolved.get(r["npc"], 0) + 1
    slack = math.sqrt(w * w + h * h) / 2000

    want = {}

    def add(cell, key, kind, ident, answer, when, source, placed, extra=None):
        want.setdefault(cell, set()).add((key, kind, ident, answer is None, answer, when, source, placed, extra))

    def listed(cell, key, kind, n, state, words, source, placed):
        if state:
            add(cell, key, kind, n, words % state[0], state[1], source, placed)
        else:
            add(cell, key, kind, n, None, None, source, placed)

    def npc(cell, n, source, placed, points):
        info = npc_info.get(n)
        if points is not None:
            best = None
            for (x, y), t in plates.get(n, {}).items():
                px, py = x * w / 1000, y * h / 1000
                for s in points:
                    d = math.sqrt((px - s["x"]) ** 2 + (py - s["y"]) ** 2)
                    if d <= reach + slack and (best is None or (d, t) < best):
                        best = (d, t)
            answer = best and "its nameplate showed %d yd from that place, nameplates reaching %d" % (math.floor(best[0] + 0.5), reach)
            add(cell, "here:%d:%d" % (n, cell), "here", n, answer, best and best[1], source, placed)
        if info and info.get("faction") and who["faction"] not in info["faction"]:
            return
        vendor = (info or {}).get("vendor") or n in lists["vendor"]
        trainer = (info or {}).get("trainer") or n in lists["trainer"]
        quest = (info or {}).get("quest") or n in quest_role
        locked = info and info.get("after") and n not in lists["vendor"] and info["after"] not in who["flagged"]
        if vendor and not locked:
            listed(cell, "sells:%d" % n, "sells", n, lists["vendor"].get(n), "sells %d items", source, placed)
        if trainer and not (info and info.get("class") and info["class"] != who["class"]):
            listed(cell, "teaches:%d" % n, "teaches", n, lists["trainer"].get(n), "lists %d services", source, placed)
        if quest:
            listed(cell, "offers:%d" % n, "offers", n, offers.get(n), "listed %d quests", source, placed)
        if not (vendor or trainer or quest) and info is None and n in friendly:
            add(cell, "window:%d" % n, "window", n, "a window of it opened" if n in opened else None, opened.get(n), source, placed)
        fights = not (vendor or trainer or quest or (info and (info.get("service") or info.get("faction"))) or n in friendly)
        if fights or cell in killed.get(n, set()):
            have = resolved.get(n, 0)
            add(cell, "drops:%d" % n, "drops", n, "known from %d resolved corpses" % have if have >= 3 else None, None,
                source, placed, have)

    placed = {}
    for s in spawns:
        if s["kind"] == "npc":
            placed.setdefault(s["id"], {}).setdefault(s["cell"], []).append(s)
    for n, cs in placed.items():
        for c, points in cs.items():
            npc(c, n, "database", "spawn", points)
    for n in npcs:
        if n in placed or not (n in at or n in seen or n in killed):
            continue
        if n in at:
            for c in at[n]:
                npc(c, n, "harvest", "opened", None)
        else:
            for c in seen.get(n, set()) | killed.get(n, set()):
                npc(c, n, "harvest", "seen", None)
    confirmable = lambda o: any(obj_info.get(o, {}).get(k) for k in ("treasure", "loot", "quest", "gather"))

    def obj(c, o, source, placed):
        node = obj_info.get(o, {}).get("gather") or gathered.get(o)
        kind = "node" if node else "object"
        when = opened_obj.get(o, {}).get(c)
        add(c, "%s:%d:%d" % (kind, o, c), kind, o, "opened from this cell" if when is not None else None, when, source, placed, node)
    here = {(s["id"], s["cell"]) for s in spawns if s["kind"] == "object"}
    for o, c in here:
        if confirmable(o):
            obj(c, o, "database", "spawn")
    for o, cs in opened_obj.items():
        for c in cs:
            if not ((o, c) in here and confirmable(o)):
                obj(c, o, "harvest", "opened")

    lua_who = lua.table_from({"faction": who["faction"], "class": who["class"],
                              "flagged": lambda q: q in who["flagged"]})
    known = lua.table_from({"npc": lambda n: to_lua(lua, npc_info.get(n)), "object": lambda o: to_lua(lua, obj_info.get(o))}) if db else None
    got = T.Map(f, MAP, m, to_lua(lua, spawns), known, lua_who)
    have = {}
    for c, l in got.items():
        lst = [dict(q.items()) for q in l.values()]
        order = [(not q.get("open"), T.ORDER[q["kind"]], q.get("npc") or q.get("object"), q["key"]) for q in lst]
        check(order == sorted(order), "run %d: cell %d's questions out of order %s" % (run, c, order))
        have[int(c)] = {(q["key"], q["kind"], q.get("npc") or q.get("object"), bool(q.get("open")), q.get("answer"), q.get("when"),
                         q["source"], q["placed"], q.get("gather") if q["kind"] in ("object", "node") else q.get("have"))
                        for q in lst}
        for q in lst:
            check(q.get("ask") and q.get("why") and (q.get("how") if q.get("open") else q.get("answer")) and
                  not (q.get("open") and q.get("answer")),
                  "run %d: a question says not what it asks, why, or what would answer it or what did: %s" % (run, q))
            check(not {"done", "complete", "blocks", "finish"} & set(q), "run %d: a question carries a completion: %s" % (run, q))
    check(have == want, "run %d (database %s): questions %s, the rules say %s" % (
        run, db, sorted((c, sorted(map(str, ts))) for c, ts in have.items() if ts != want.get(c)),
        sorted((c, sorted(map(str, ts))) for c, ts in want.items() if ts != have.get(c))))
    if not db:
        check(all(t[6] == "harvest" for ts in have.values() for t in ts), "run %d: a question with no database is not Harvest's" % run)


def literals(text):
    """The string literals of Lua source text, comments passed over."""
    out, i, n = [], 0, len(text)
    while i < n:
        c = text[i]
        if text.startswith("--", i):
            m = re.match(r"--\[(=*)\[", text[i:])
            if m:
                end = text.find("]" + m.group(1) + "]", i)
                i = n if end < 0 else end + len(m.group(1)) + 2
            else:
                end = text.find("\n", i)
                i = n if end < 0 else end
        elif c in "\"'":
            j = i + 1
            while j < n and text[j] != c and text[j] != "\n":
                j += 2 if text[j] == "\\" else 1
            out.append(text[i:j + 1])
            i = j + 1
        elif c == "[" and re.match(r"\[(=*)\[", text[i:]):
            m = re.match(r"\[(=*)\[", text[i:])
            end = text.find("]" + m.group(1) + "]", i)
            out.append(text[i:end])
            i = n if end < 0 else end + len(m.group(1)) + 2
        else:
            i += 1
    return out

if __name__ == "__main__":
    main()
