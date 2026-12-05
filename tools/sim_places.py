"""A simulated world with ground truth, to judge where the Compendium says creatures stand
(addon/Harvest_Checklist/Places.lua) against where they really stood.

    python -I tools/sim_places.py [seed] [minutes]     the full run: a table per creature
    python -I tools/sim_places.py --test               the small fast case (tools/test_all.py)

A city of Orgrimmar's size (1,600 x 1,100 yd), a player touring it on foot, and creatures whose
every second is known: a vendor and a pair of guards standing still, a patrol walking a loop, one
walking in and out of a building, three orphans of one ID wandering a quarter (one dies and comes
back as a new life), and a crowd standing by the bank. The game is sensed only as measured
(player/research/plate-triangulation-results.md): a plate comes near 41.2 yd and goes near 40.3,
each a little blurred; interaction distances 1 and 4 a sharp ring at the creature's own 27.5 to
29.6 yd, 2 and 3 at 9.5; plates flicker out and back inside their reach (height, and what the
probe could not name: many edges were not distance); the client's culling drops every plate and
shows it again within a tenth of a second now and then; everything polled every 0.2 s as Edges.lua
does, the path an "at" each half second the player has moved 0.5% of the map (Path.lua), times
in whole seconds, the creature's speed and run speed on its edges (schema 21). Every line is
written by Harvest's own Model.lua and read back by Records.lua into Places.lua's T.Add, as in the
game.

Each creature is scored on what was drawn (spots, areas, where it roams: their 4 yd squares):
  seen     the share of its true places while its plate showed that lie in the drawn ground
  all      the same over every second of each life between its first and last sighting
  drawn    the yards drawn over the yards it truly stood in over those seconds (1.0 is exact)
and, for each true place seen but not drawn, which rule lost it: the carve (T.NEVER's squares
looked at often, never there), the absence cut (T.ABSENT round points its plate was missing at),
or the solve itself. Rules are compared on the same journal: today's, without the speed, without
the carve, and the per-sighting carve (each look's ring keeps something; its squares otherwise
cut once looked at T.NEVER times with the creature ruled out there).
"""
import math
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import luagame  # noqa: E402

ROOT = os.path.dirname(HERE)
ADDON = os.path.join(ROOT, "addon", "Harvest_Checklist")
MODEL = os.path.join(ROOT, "addon", "Harvest", "Model.lua")

W, H = 1600.0, 1100.0  # yards: Orgrimmar's map
MAP = 85
POLL = 0.2  # Edges.lua's interval
PATH_PERIOD, PATH_MOVED = 0.5, 5  # Path.lua: seconds between looks, thousandths moved
# measured (plate-triangulation-results.md): plates come at 41.2, go at 40.3, sd of the blur unmeasured
COME, GO, BLUR = 41.2, 40.3, 0.5
RING2 = 9.5
FLICKER = 1 / 90.0  # a shown plate going short of its reach, per second (run 7: several a minute near walls)
CULL = 1 / 240.0  # the client's culling, per second
WALK, RUN = 2.5, 7.0
HEADER = {"kind": "session", "schema": 21, "start": "login", "nameplateShowFriendlyNpcs": "1",
          "nameplateShowEnemies": "1", "nameplateShowEnemyMinus": "1", "nameplateShowAll": "1",
          "nameplateShowOffscreen": "1", "nameplateMaxDistance": "45"}
CALM = {"tap": False, "combat": False, "target": False, "threat": -1}


def th(x, y):
    return x / W * 1000, y / H * 1000


class Mover:
    """A path of waypoints walked at a speed, pausing at each for its wait: position at any time."""

    def __init__(self, legs, speed):
        # legs: [(x, y, wait)], looped
        self.t, self.pts = [], []
        t = 0.0
        x0, y0, w0 = legs[0]
        for k in range(len(legs) + 1):
            x, y, w = legs[k % len(legs)]
            if k:
                t += math.hypot(x - px, y - py) / speed
            self.t.append(t)
            self.pts.append((x, y))
            t += w
            self.t.append(t)
            self.pts.append((x, y))
            px, py = x, y
        self.period = t

    def at(self, t):
        t = t % self.period if self.period > 0 else 0
        ts = self.t
        lo, hi = 0, len(ts) - 1
        while lo < hi - 1:
            mid = (lo + hi) // 2
            if ts[mid] <= t:
                lo = mid
            else:
                hi = mid
        a, b = ts[lo], ts[hi]
        (x0, y0), (x1, y1) = self.pts[lo], self.pts[hi]
        u = 0 if b <= a else (t - a) / (b - a)
        moving = (x0, y0) != (x1, y1)
        return x0 + (x1 - x0) * u, y0 + (y1 - y0) * u, moving


def wander(r, box, n, waits):
    x0, y0, x1, y1 = box
    return [(r.uniform(x0, x1), r.uniform(y0, y1), r.uniform(*waits)) for _ in range(n)]


class Life:
    def __init__(self, npc, guid, mover, born=0.0, dies=None, ring1=None, offset=0.0):
        self.npc, self.guid, self.mover = npc, guid, mover
        self.born, self.dies, self.offset = born, dies, offset
        self.ring1 = ring1
        self.shown, self.bits, self.back = False, None, None
        self.number = {}  # session -> its life number there

    def alive(self, t):
        return t >= self.born and (self.dies is None or t < self.dies)

    def at(self, t):
        return self.mover.at(t + self.offset)


def world(r):
    """The creatures, each { name, npc, kind, lives }."""
    things = []
    k = [0]

    def guid(npc):
        k[0] += 1
        return "Creature-0-1-1-1-%d-%010X" % (npc, k[0])

    def still(x, y):
        return Mover([(x, y, 1.0)], WALK)

    def ring1():
        return r.uniform(27.5, 29.6)

    things.append(("vendor", 101, "stands", [Life(101, guid(101), still(800, 500), ring1=ring1())]))
    things.append(("guards", 102, "stands", [Life(102, guid(102), still(820, 560), ring1=ring1()),
                                              Life(102, guid(102), still(760, 470), ring1=ring1())]))
    loop = Mover([(640, 560, 2), (760, 560, 2), (760, 620, 2), (640, 620, 2)], WALK)
    things.append(("patrol", 201, "roams", [Life(201, guid(201), loop, ring1=ring1())]))
    inout = Mover([(880, 420, 20), (900, 450, 0), (930, 452, 25), (900, 450, 0)], WALK)
    things.append(("in and out", 202, "roams", [Life(202, guid(202), inout, ring1=ring1())]))
    box = (600, 380, 680, 430)
    orphans = []
    for q in range(3):
        mv = Mover(wander(r, box, 12, (2, 25)), WALK)
        orphans.append(Life(301, guid(301), mv, ring1=ring1()))
    orphans[2].dies = 900.0
    orphans.append(Life(301, guid(301), Mover(wander(r, box, 12, (2, 25)), WALK), born=960.0, ring1=ring1()))
    things.append(("orphans", 301, "roams", orphans))
    crowd = []
    for q in range(6):
        crowd.append(Life(900 + q, guid(900 + q), still(1000 + 6 * q, 700 + 4 * (q % 2)), ring1=ring1()))
    things.append(("crowd", 900, "stands", crowd))
    return things


def tour(r, minutes):
    """The player: on foot round the city's places, a pause at each."""
    stops = [(800, 520), (700, 590), (640, 405), (900, 430), (1010, 690), (760, 480), (660, 600),
             (620, 380), (700, 440), (840, 560), (930, 452), (600, 520), (720, 360), (1000, 640)]
    legs = []
    for _ in range(int(minutes * 3) + 8):
        x, y = r.choice(stops)
        legs.append((x + r.uniform(-15, 15), y + r.uniform(-15, 15), r.uniform(0, 20)))
    return Mover(legs, RUN)


def journal(lua, seed, minutes, sessions=2):
    """The journal Harvest would write over the walk, its lines through Model.lua; and the truth."""
    r = random.Random(seed)
    M = lua.globals().Harvest.Model
    things = world(r)
    lives = [l for (_, _, _, ls) in things for l in ls]
    player = tour(r, minutes)
    end = minutes * 60.0
    lines = []
    start = 1_700_000_000
    session_len = end / sessions
    seen = {id(l): [] for l in lives}  # the seconds its plate showed
    rec_count = [0]

    def write(rec, t, t0):
        rec = {k: v for k, v in rec.items() if v is not None}
        tab = lua.table_from({k: (lua.table_from(v) if isinstance(v, dict) else v) for k, v in rec.items()})
        lines.append(M.Line(tab, int(t - t0)))
        rec_count[0] += 1

    t = 0.0
    for s in range(sessions):
        t0 = t
        head = dict(HEADER, time=start + int(t0))
        write(head, t0, t0)
        number = 0
        last_at, next_look = None, t0
        for l in lives:
            l.shown, l.bits = False, None
        burst_at = None
        while t < t0 + session_len - 1e-9:
            px, py = player.at(t)[:2]
            ms = int(t * 1000) + 500000
            # the path: a look every half second, written when moved 0.5% of the map
            if t >= next_look:
                next_look = t + PATH_PERIOD
                x, y = th(px, py)
                if last_at is None or (x - last_at[0]) ** 2 + (y - last_at[1]) ** 2 > PATH_MOVED ** 2:
                    last_at = (x, y)
                    write({"kind": "at", "map": MAP, "x": round(x, 3), "y": round(y, 3)}, t, t0)
            cull = r.random() < CULL * POLL
            x, y = th(px, py)
            x, y = round(x, 3), round(y, 3)
            for l in lives:
                alive = l.alive(t)
                cx, cy, moving = l.at(t)
                d = math.hypot(cx - px, cy - py)
                bits = (9 if d <= l.ring1 + r.gauss(0, 0.1) else 0) | (6 if d <= RING2 + r.gauss(0, 0.1) else 0)
                speed = WALK if moving else 0.0

                def edge(kind, near, dead=False):
                    if s not in l.number:
                        nonlocal number
                        number += 1
                        l.number[s] = number
                        write({"kind": "life", "life": number, "npc": l.npc, "guid": l.guid}, t, t0)
                    write(dict(CALM, kind="edge", edge=kind, npc=l.npc, life=l.number[s], near=near, dead=dead,
                               loading=False, map=MAP, x=x, y=y, ms=ms, speed=speed, runspeed=RUN), t, t0)
                if not alive:
                    if l.shown:
                        l.shown = False
                        edge("out", bits, dead=True)
                    continue
                if l.shown:
                    seen[id(l)].append(t)
                    if d > GO + r.gauss(0, BLUR):
                        l.shown = False
                        edge("out", 0 if d > l.ring1 else bits)
                    elif cull:
                        edge("out", bits)
                        edge("in", bits)
                    elif r.random() < FLICKER * POLL:
                        l.shown = False
                        l.back = t + r.uniform(1, 4)
                        edge("out", bits)
                    elif bits != l.bits:
                        l.bits = bits
                        edge("near", bits)
                elif d <= COME + r.gauss(0, BLUR) and (l.back is None or t >= l.back):
                    l.shown, l.bits, l.back = True, bits, None
                    edge("in", bits)
            t += POLL
        t = t0 + session_len
    return "\n".join(lines), things, seen, end


def load(lua):
    lua.execute("Harvest = {} HarvestChecklist = {}")
    lua.execute(open(MODEL, encoding="utf-8").read())
    G = lua.execute(open(os.path.join(ADDON, "Grid.lua"), encoding="utf-8").read())
    Rec = lua.execute(open(os.path.join(ADDON, "Records.lua"), encoding="utf-8").read())
    T = lua.execute(open(os.path.join(ADDON, "Places.lua"), encoding="utf-8").read())
    return G, Rec, T


def fold(lua, Rec, T, text, m):
    f = T.Facts()
    T.Sizes(lambda _map: m)
    scope = [None]

    def take(rec, time):
        if rec.kind == "session":
            scope[0] = rec.time
        T.Add(f, rec, time, scope[0], 45)
    Rec.Read(text, take)
    return f


def squares_of(shape):
    out = set()
    if not shape:
        return out
    for j in range(int(shape.j0), int(shape.j1) + 1):
        row = shape.rows[j]
        if row is None:
            continue
        spans = list(row.values())
        for k in range(0, len(spans), 2):
            for i in range(int(spans[k]), int(spans[k + 1]) + 1):
                out.add((i, j))
    return out


def circle(x, y, rad, S):
    out = set()
    for j in range(math.floor((y - rad) / S), math.floor((y + rad) / S) + 1):
        for i in range(math.floor((x - rad) / S), math.floor((x + rad) / S) + 1):
            if math.hypot((i + 0.5) * S - x, (j + 0.5) * S - y) <= rad + S * 0.71:
                out.add((i, j))
    return out


def drawn(lua, G, T, f, m, npc, rule=None):
    """The squares drawn for npc: spots (their circles), areas and where it roams; rule changes
    the carve (Python's, on the uncarved places: 'sighting')."""
    p = T.Places(f, MAP, m, npc)
    S = G.SHAPE
    sq = set()
    for s in p.spots.values():
        sq |= circle(s.x, s.y, s.r, S)
    for a in p.areas.values():
        sq |= squares_of(T.Shape(a))
    if p.roams:
        sq |= squares_of(p.roams)
    return sq, p


def sighting_carve(lua, T, f, m, npc, uncarved, rings, never):
    """The per-sighting rule: a square looked at `never` times or more with the creature ruled out
    there (looks less the looks it lay in one of its rings) is cut, except that each ring keeps the
    squares of it that had most support (there / looks) when every square of it would go."""
    occ = T.Occupancy(f, MAP, m, npc)
    if not occ:
        return uncarved
    cells = {}
    for j, row in occ.cells.items():
        for i, c in row.items():
            cells[(int(i), int(j))] = (int(c[1]), int(c[2]))
    holes = {q for q in uncarved if q in cells and cells[q][0] - cells[q][1] >= never}
    keep = set()
    for ring in rings:
        inside = [q for q in ring if q in uncarved]
        if inside and all(q in holes for q in inside):
            best = max(cells.get(q, (1, 0))[1] / max(1, cells.get(q, (1, 0))[0]) for q in inside)
            keep |= {q for q in inside if cells.get(q, (1, 0))[1] / max(1, cells.get(q, (1, 0))[0]) >= best}
    return uncarved - (holes - keep)


def rings_of(text, lua, Rec, T, G, m, npc, things):
    """Each trusted look's ring round the player for npc's lives whose plates showed (the solver's
    st: the interaction distances' bands and the plate's reach), as squares."""
    S, R = G.SHAPE, G.REACH
    shown, bits, out = {}, {}, []
    near = [(T.NEAR[i][1], T.NEAR[i][2]) for i in range(1, 5)]
    plate_hi = 45 + T.PLATE

    def take(rec, time):
        if rec.kind == "edge" and rec.npc == npc:
            key = (rec.life,)
            if rec.edge == "out":
                shown.pop(key, None)
            else:
                shown[key] = int(rec.near or 0)
        elif rec.kind == "session":
            shown.clear()
        elif rec.kind == "at" and shown:
            px, py = rec.x / 1000 * m.w, rec.y / 1000 * m.h
            for b in shown.values():
                lo, hi = 0.0, float(plate_hi)
                for i, (a, z) in enumerate(near):
                    if b & (1 << i):
                        hi = min(hi, z)
                    else:
                        lo = max(lo, a)
                ring = set()
                for j in range(math.floor((py - R) / S), math.floor((py + R) / S) + 1):
                    for i in range(math.floor((px - R) / S), math.floor((px + R) / S) + 1):
                        d = math.hypot((i + 0.5) * S - px, (j + 0.5) * S - py)
                        if d <= R and lo <= d <= hi:
                            ring.add((i, j))
                if ring:
                    out.append(ring)
    Rec.Read(text, take)
    return out


def track(text, lua, Rec, T, G, m, npc, speed=RUN):
    """A prototype here, not the addon's: each life's track as sets of squares, its readings (every
    trusted look and edge while its plate showed: the ring round the player then) filtered forward
    and back, each reading's ring cut to what the one before and after allow once widened by how far
    it can move between them (speed x (seconds apart + T.LAG)); a reading no other agrees with
    stands alone. What it draws is every reading's smoothed set."""
    S = G.SHAPE
    near = [(T.NEAR[i][1], T.NEAR[i][2]) for i in range(1, 5)]
    plate_hi = 45 + T.PLATE
    shown, reads = {}, {}
    scope = [None]

    def ring(px, py, b):
        lo, hi = 0.0, float(plate_hi)
        for i, (a, z) in enumerate(near):
            if b & (1 << i):
                hi = min(hi, z)
            else:
                lo = max(lo, a)
        out = set()
        for j in range(math.floor((py - hi) / S), math.floor((py + hi) / S) + 1):
            for i in range(math.floor((px - hi) / S), math.floor((px + hi) / S) + 1):
                d = math.hypot((i + 0.5) * S - px, (j + 0.5) * S - py)
                if lo - S * 0.71 <= d <= hi + S * 0.71:
                    out.add((i, j))
        return out

    def take(rec, time):
        if rec.kind == "session":
            scope[0] = rec.time
            shown.clear()
        elif rec.kind == "life":
            pass
        elif rec.kind == "edge" and rec.npc == npc:
            key = (scope[0], rec.life)
            if rec.edge == "out":
                shown.pop(key, None)
                return
            shown[key] = int(rec.near or 0)
            px, py = rec.x / 1000 * m.w, rec.y / 1000 * m.h
            reads.setdefault(key, []).append((time, ring(px, py, shown[key])))
        elif rec.kind == "at" and shown:
            px, py = rec.x / 1000 * m.w, rec.y / 1000 * m.h
            for key, b in shown.items():
                reads.setdefault(key, []).append((time, ring(px, py, b)))
    Rec.Read(text, take)

    def dilate(sq, rad):
        k = int(math.ceil(rad / S))
        offs = [(di, dj) for di in range(-k, k + 1) for dj in range(-k, k + 1)
                if math.hypot(max(0, abs(di) - 1) * S, max(0, abs(dj) - 1) * S) <= rad]
        return {(i + di, j + dj) for (i, j) in sq for (di, dj) in offs}

    out = set()
    for key, rs in reads.items():
        fwd = []
        for k, (t, r) in enumerate(rs):
            if k:
                d = speed * (t - rs[k - 1][0] + T.LAG)
                cut = r & dilate(fwd[-1], d) if d < 200 else r
                fwd.append(cut or r)
            else:
                fwd.append(r)
        back = fwd[-1]
        out |= back
        for k in range(len(rs) - 2, -1, -1):
            d = speed * (rs[k + 1][0] - rs[k][0] + T.LAG)
            cut = fwd[k] & dilate(back, d) if d < 200 else fwd[k]
            back = cut or fwd[k]
            out |= back
    return out


def truth(things, seen, npc, S):
    """npc's true squares while seen, and over each life's first to last sighting (each second)."""
    lives = [l for (_, n, _, ls) in things for l in ls if l.npc == npc]
    at_seen, at_all = [], []
    for l in lives:
        ts = seen[id(l)]
        if not ts:
            continue
        for t in ts[::5]:
            x, y, _ = l.at(t)
            at_seen.append((math.floor(x / S), math.floor(y / S)))
        t = ts[0]
        while t <= ts[-1]:
            if l.alive(t):
                x, y, _ = l.at(t)
                at_all.append((math.floor(x / S), math.floor(y / S)))
            t += 1.0
    return at_seen, at_all


def score(sq, at_seen, at_all):
    def share(pts):
        return sum(1 for q in pts if q in sq) / len(pts) if pts else float("nan")
    true_area = len(set(at_all))
    return share(at_seen), share(at_all), (len(sq) / true_area if true_area else float("nan"))


def run(seed, minutes, sessions=2, quiet=False):
    lua = luagame.runtime()
    G, Rec, T = load(lua)
    m = G.Map(W, H)
    text, things, seen, end = journal(lua, seed, minutes, sessions)
    S = G.SHAPE
    never = T.NEVER
    rows = []
    ids = [(name, npc, kind) for (name, npc, kind, _) in things]
    # one fold per rule (a solve's cuts are kept with its facts)
    variants = {}
    f = fold(lua, Rec, T, text, m)
    variants["today"] = f
    f2 = fold(lua, Rec, T, text, m)
    for k in list(f2.speeds.keys()):
        f2.speeds[k] = None
    variants["no speed"] = f2
    T.NEVER = 10 ** 9
    f3 = fold(lua, Rec, T, text, m)
    variants["no carve"] = f3
    for name, npc, kind in ids:
        npcs = [npc] if npc != 900 else [900 + q for q in range(6)]
        res = {}
        for vname in ("today", "no speed", "no carve", "sighting", "track"):
            sq_all, ats, ata = set(), [], []
            for n in npcs:
                a_s, a_a = truth(things, seen, n, S)
                ats += a_s
                ata += a_a
                if vname == "track":
                    sq = track(text, lua, Rec, T, G, m, n) if kind == "roams" else drawn(lua, G, T, variants["today"], m, n)[0]
                elif vname == "sighting":
                    T.NEVER = 10 ** 9
                    unc, _ = drawn(lua, G, T, variants["no carve"], m, n)
                    T.NEVER = never
                    sq = sighting_carve(lua, T, variants["today"], m, n, unc,
                                        rings_of(text, lua, Rec, T, G, m, n, things), never)
                else:
                    T.NEVER = 10 ** 9 if vname == "no carve" else never
                    sq, _ = drawn(lua, G, T, variants[vname], m, n)
                    T.NEVER = never
                sq_all |= sq
            res[vname] = score(sq_all, ats, ata) + (len(sq_all),)
        rows.append((name, kind, res))
    if not quiet:
        print("seed %d, %d minutes, %d sessions, %d journal lines" % (seed, minutes, sessions, text.count("\n") + 1))
        print("%-11s %-6s | %-24s | %-24s | %-24s | %-24s | %-24s" % ("creature", "kind", "today", "no speed", "no carve",
                                                                      "per sighting", "track (prototype)"))
        print("%-11s %-6s | %s" % ("", "", " | ".join(["seen  all   drawn  sq  "] * 5)))
        for name, kind, res in rows:
            cols = []
            for v in ("today", "no speed", "no carve", "sighting", "track"):
                a, b, c, n = res[v]
                cols.append("%4.2f  %4.2f  %5.1f %4d" % (a, b, c, n))
            print("%-11s %-6s | %s" % (name, kind, " | ".join(cols)))
    return rows


def main(argv):
    if argv and argv[0] == "--test":
        rows = run(7, 15, quiet=True)
        bad = []
        for name, kind, res in rows:
            seen_share = res["today"][0]
            if kind == "stands" and seen_share == seen_share and not seen_share >= 0.99:
                bad.append("%s: %.2f of its true places while seen are drawn" % (name, seen_share))
            if res["today"][3] > res["no carve"][3]:
                bad.append("%s: the carve drew more than no carve" % name)
        for b in bad:
            print(b)
        print("sim places: %d creatures, %d problems" % (len(rows), len(bad)))
        sys.exit(1 if bad else 0)
    seed = int(argv[0]) if argv else 1
    minutes = float(argv[1]) if len(argv) > 1 else 30
    run(seed, minutes)


if __name__ == "__main__":
    main(sys.argv[1:])
