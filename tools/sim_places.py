"""A simulated world with ground truth, to judge where the Compendium says creatures stand
(addon/Harvest_Checklist/Places.lua) against where they really stood.

    python -I tools/guard.py tools/sim_places.py [seed] [minutes]     the full run: a table per creature
    python -I tools/guard.py tools/sim_places.py --test               the small fast case (tools/test_all.py)

A city of Orgrimmar's size (1,600 x 1,100 yd), a player touring it on foot, and creatures whose
every second is known: a vendor and a pair of guards standing still, a patrol walking a loop, one
walking in and out of a building, three orphans of one ID wandering a quarter (one dies and comes
back as a new life), and a crowd standing by the bank. The game is sensed only as measured
(player/research/plate-triangulation-results.md): a plate comes near 41.2 yd and goes near 40.3,
each a little blurred; interaction distances 1 and 4 a sharp ring at the creature's own 27.5 to
29.6 yd, 2 and 3 at 9.5; a 30 yd spell's range from 0.8 to 3.7 yd past it, each reading its own; plates flicker out and back inside their reach (height, and what the
probe could not name: many edges were not distance); the client's culling drops every plate and
shows it again within a tenth of a second now and then; everything polled every 0.2 s as Edges.lua
does, the path an "at" each half second the player has moved 0.5% of the map (Path.lua), times
in whole seconds, the creature's speed and run speed on its edges (schema 21), none of them the player's target (mine, schema 22). Every line is
written by Harvest's own Model.lua and read back by Records.lua into Places.lua's T.Add, as in the
game.

Each creature is scored on what was drawn (spots, areas, and where a moving one may be, Sure and Weakly
together and Sure alone: their 4 yd squares):
  seen     the share of its true places while its plate showed that lie in the drawn ground
  all      the same over every second of each life between its first and last sighting
  drawn    the yards drawn over the yards it truly stood in over those seconds (1.0 is exact)
and every case the solver once got wrong (CASES) is run by tools/test_sim_places.py, which fails
when a standing creature's true places are not all drawn, while seen or over its lives, or it is called
moved; a moving one's
tiers have their recall said (Places' T.Tiers: what its readings bound, never a guarantee).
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
# a spell's range (the one rung, Edges.lua's "rungs"): within it from up to this far past its maximum, each
# reading its own, the least and most read past one on the real journal's lives read standing still (2026-12-05)
RUNG, RANGE_PAST = 30.0, (0.8, 3.7)
FLICKER = 1 / 90.0  # a shown plate going short of its reach, per second (run 7: several a minute near walls)
CULL = 1 / 240.0  # the client's culling, per second
WALK, RUN = 2.5, 7.0
HEADER = {"kind": "session", "schema": 22, "start": "login", "nameplateShowFriendlyNpcs": "1",
          "nameplateShowEnemies": "1", "nameplateShowEnemyMinus": "1", "nameplateShowAll": "1",
          "nameplateShowOffscreen": "1", "nameplateMaxDistance": "45"}
CALM = {"tap": False, "combat": False, "target": False, "threat": -1, "mine": False}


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
        self.shown, self.bits, self.back, self.within = False, None, None, None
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
        rungs = lua.table_from({1: lua.table_from({"spell": 9001, "min": 0, "max": RUNG})})
        lines.append(M.Line(lua.table_from({"kind": "rungs", "rows": rungs}), 0))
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
                within = 1 if d <= RUNG + r.uniform(*RANGE_PAST) else 0
                speed = WALK if moving else 0.0

                def edge(kind, near, dead=False):
                    if s not in l.number:
                        nonlocal number
                        number += 1
                        l.number[s] = number
                        write({"kind": "life", "life": number, "npc": l.npc, "guid": l.guid}, t, t0)
                    write(dict(CALM, kind="edge", edge=kind, npc=l.npc, life=l.number[s], near=near, dead=dead,
                               loading=False, map=MAP, x=x, y=y, ms=ms, speed=speed, runspeed=RUN, range={9001: within}), t, t0)
                    l.within = within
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
                    elif within != l.within:
                        edge("range", bits)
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
    lua.execute(open(os.path.join(ADDON, "Sources.lua"), encoding="utf-8").read())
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


def drawn(lua, G, T, f, m, npc):
    """The squares drawn for npc: spots (their circles) and areas with where it Weakly may be while it
    moves (Weakly holds Sure), and with Sure alone (T.Tiers' two tiers)."""
    p = T.Places(f, MAP, m, npc)
    S = G.SHAPE
    sq = set()
    for s in p.spots.values():
        sq |= circle(s.x, s.y, s.r, S)
    for a in p.areas.values():
        sq |= squares_of(T.Shape(a))
    tiers = T.Tiers(f, MAP, m, npc, p.movers, lua.eval("function() end")) if p.movers else None  # no frame to yield to here
    sure = sq | (squares_of(tiers.sure) if tiers and tiers.sure else set())
    if tiers and tiers.weak:
        sq |= squares_of(tiers.weak)
    return sq, p, sure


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
    f = fold(lua, Rec, T, text, m)
    rows = []
    for name, npc, kind, _ in things:
        npcs = [npc] if npc != 900 else [900 + q for q in range(6)]
        sq_all, sq_sure, ats, ata, moved = set(), set(), [], [], False
        for n in npcs:
            a_s, a_a = truth(things, seen, n, S)
            ats += a_s
            ata += a_a
            sq, p, sure = drawn(lua, G, T, f, m, n)
            sq_all |= sq
            sq_sure |= sure
            moved = moved or bool(p.moved)
        rows.append((name, kind, score(sq_all, ats, ata) + (len(sq_all),), score(sq_sure, ats, ata) + (len(sq_sure),), moved))
    if not quiet:
        print("seed %d, %d minutes, %d sessions, %d journal lines" % (seed, minutes, sessions, text.count("\n") + 1))
        print("%-11s %-6s | Sure + Weakly: seen  all   drawn  sq | Sure: seen  all   drawn  sq" % ("creature", "kind"))
        for name, kind, (a, b, c, n), (sa, sb, sc, sn), _ in rows:
            print("%-11s %-6s |                %4.2f  %4.2f  %5.1f %4d |       %4.2f  %4.2f  %5.1f %4d" % (name, kind, a, b, c, n, sa, sb, sc, sn))
    return rows


# the cases the solver once got wrong (tools/test_sim_places.py): (seed, minutes)
CASES = [(1, 30), (7, 15), (11, 30)]


def main(argv):
    if argv and argv[0] == "--test":
        bad = []
        for seed, minutes in CASES:
            for name, kind, (seen_share, all_share, drawn_x, _), (s_seen, s_all, s_x, _), moved in run(seed, minutes, quiet=True):
                if kind == "stands":
                    # a standing creature never moved: its readings lie within the margins measured (T.RANGE's
                    # too narrow called Lumak, a trainer, a mover, 2026-12-05)
                    if moved:
                        bad.append("seed %d, %d min, %s: standing, called moved" % (seed, minutes, name))
                    # a standing creature's every true place drawn, while seen and over each life
                    for what, share in (("seen", seen_share), ("all", all_share)):
                        if share == share and share < 0.99:
                            bad.append("seed %d, %d min, %s: %.2f of its true places (%s) drawn" % (seed, minutes, name, share, what))
                else:
                    # a moving one's tiers: their recall said, never a guarantee (T.Tiers keeps what its
                    # readings bound; a creature unseen longer than a plate's reach takes may be anywhere)
                    print("seed %d, %d min, %-10s Sure + Weakly %.2f seen %.2f all at %.1fx | Sure %.2f seen %.2f all at %.1fx"
                          % (seed, minutes, name, seen_share, all_share, drawn_x, s_seen, s_all, s_x))
        for b in bad:
            print(b)
        print("sim places: %d cases, %d problems" % (len(CASES), len(bad)))
        sys.exit(1 if bad else 0)
    seed = int(argv[0]) if argv else 1
    minutes = float(argv[1]) if len(argv) > 1 else 30
    run(seed, minutes)


if __name__ == "__main__":
    main(sys.argv[1:])
