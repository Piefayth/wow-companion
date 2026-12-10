"""The Crown (Places.lua's T.Crown, drawn by WowCompanion_Nav's Arrow.lua): what each of twelve ways from
the player holds of a creature's area's heat (python -I tools/guard.py tools/test_crown.py; needs lupa).

Random areas (shapes of 4 yd squares), random occupancy (looks and times there per square), random
players, squares gone to, seen at and just looked at, ground a walk does not reach, and a square aimed at;
against a plain recount in Python:
  0. the ways' bearings, literally: a square due north of the player is way 1, east 4, south 7, west 10
  1. each way is the squares of the area that keep allows, but the player's own, whose bearing from the
     middle of the player's square (clockwise from north, the map's up) is nearest the way's; a square's
     warmth there / (looks + empty), unknown when looked at fewer than empty times
  2. a way's w is its warmest not gone to over the warmest of all ways (0 when none is warm); unknown only
     when it holds no square looked at enough; notched when a square gone to is as warm as its warmest
     not gone to; absent when it holds none of the area
  3. best is the warmest square neither gone to nor seen at, the nearest of equals; but the square aimed
     at stays while it is a candidate unless best's Wilson lower bound is above its upper; nil when none
     is warm
  4. under is the square the player stands on, with its counts and whether it was gone to
  5. unlooked is the nearest unknown square neither gone to nor just looked at
  6. T.CrownJob stepped a row at a time answers as T.Crown does
"""
import math
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import luagame  # noqa: E402  (contained)

ADDON = os.path.join(os.path.dirname(HERE), "addon", "Harvest_Checklist")
EMPTY = 10


Z = 1.959964


def wilson(there, looks):
    p, z2 = there / looks, Z * Z / looks
    mid = (p + z2 / 2) / (1 + z2)
    half = Z * math.sqrt(p * (1 - p) / looks + z2 / (4 * looks)) / (1 + z2)
    return mid - half, mid + half


def way_of(dx, dy):
    """The way (1..12) of a square dx east, dy south of the player."""
    return int(math.floor((math.atan2(dx, -dy) / (2 * math.pi) * 12) + 0.5)) % 12 + 1


def main():
    lua = luagame.runtime()
    lua.execute("Harvest = {}")
    lua.execute(open(os.path.join(ADDON, "Grid.lua"), encoding="utf-8").read())
    T = lua.execute(open(os.path.join(ADDON, "Places.lua"), encoding="utf-8").read())
    S = 4
    problems = []
    # 0: the bearings, literally
    one = lua.table_from({"step": S, "rows": lua.table_from({j: lua.table_from([0, 20]) for j in range(0, 21)})})
    E = lua.table_from({})
    every = lambda x, y: True
    ways = T.Crown(one, None, 10, 10, every, E, E, E, None, EMPTY)[0]
    for k in (1, 4, 7, 10):
        if not (ways[k] and ways[k].unknown):
            problems.append("0: way %d holds no ground of a square area round the player" % k)
    for (di, dj), want in (((0, -5), 1), ((5, 0), 4), ((0, 5), 7), ((-5, 0), 10)):
        lone = lua.table_from({"step": S, "rows": lua.table_from({10 + dj: lua.table_from([10 + di, 10 + di])})})
        w = T.Crown(lone, None, 10, 10, every, E, E, E, None, EMPTY)[0]
        got = [k for k in range(1, 13) if w[k]]
        if got != [want]:
            problems.append("0: a square %s of the player is way %s, want %d" % ((di, dj), got, want))
    rng = random.Random(11)
    for case in range(400):
        rows, squares = {}, []
        j0, h = rng.randint(0, 40), rng.randint(3, 30)
        for j in range(j0, j0 + h):
            i = rng.randint(0, 20)
            runs = []
            for _ in range(rng.randint(1, 3)):
                a = i + rng.randint(0, 4)
                b = a + rng.randint(0, 15)
                runs += [a, b]
                squares += [(x, j) for x in range(a, b + 1)]
                i = b + 2
            rows[j] = runs
        looks, there, visited, seen, fresh, blocked = {}, {}, set(), set(), set(), set()
        for sq in squares:
            r = rng.random()
            if r < 0.05:
                blocked.add(sq)
            if r < 0.25:
                if rng.random() < 0.2:
                    fresh.add(sq)
                continue  # never looked at
            n = rng.randint(1, 40) if r < 0.4 else rng.randint(EMPTY, 60)
            looks[sq] = n
            there[sq] = rng.randint(0, n) if rng.random() < 0.5 else 0
            if rng.random() < 0.05:
                visited.add(sq)
            elif rng.random() < 0.04:
                seen.add(sq)
        if rng.random() < 0.5:
            pi, pj = rng.choice(squares)
        else:
            pi, pj = rng.randint(-5, 40), rng.randint(j0 - 5, j0 + h + 5)
        px, py = (pi + 0.5) * S, (pj + 0.5) * S
        candidates = [sq for sq in squares if sq not in blocked and sq != (pi, pj) and looks.get(sq, 0) >= EMPTY
                      and sq not in visited and sq not in seen and there[sq] > 0]
        current = rng.choice(candidates) if candidates and rng.random() < 0.5 else None
        shape = lua.table_from({"step": S, "rows": lua.table_from({j: lua.table_from(r) for j, r in rows.items()})})
        a = lua.table_from({"looks": lua.table_from({}), "there": lua.table_from({})})
        for (i, j), n in looks.items():
            if a.looks[j] is None:
                a.looks[j] = lua.table_from({})
                a.there[j] = lua.table_from({})
            a.looks[j][i] = n
            a.there[j][i] = there[(i, j)]
        keep = lambda x, y: (int(math.floor(x / S)), int(math.floor(y / S))) not in blocked
        key = lambda sqs: lua.table_from({"%d %d" % sq: True for sq in sqs})
        ways, best, under, unlooked, _ = T.Crown(shape, a, pi, pj, keep, key(visited), key(seen), key(fresh),
                                              current and "%d %d" % current, EMPTY)
        # the same done a row a step (T.CrownJob, as the Compendium runs it in slices)
        job = T.CrownJob(shape, a, pi, pj, keep, key(visited), key(seen), key(fresh), current and "%d %d" % current, EMPTY)
        stepped = 0
        while not job.Step(lambda: False):
            stepped += 1
            if stepped > 10000:
                break
        same = lambda u, v: (u is None and v is None) or (u is not None and v is not None and dict(u) == dict(v))
        if not (same(job.best, best) and same(job.under, under) and same(job.unlooked, unlooked)
                and all(same(job.ways[k], ways[k]) for k in range(1, 13))):
            problems.append("6 case %d: in slices the Crown answers otherwise" % case)
        raw, notch, unknown, want_best, want_unlooked = {}, {}, set(), None, None
        for (i, j) in squares:
            if (i, j) in blocked or (i, j) == (pi, pj):
                continue
            x, y = (i + 0.5) * S, (j + 0.5) * S
            k = way_of(x - px, y - py)
            d2 = (x - px) ** 2 + (y - py) ** 2
            n = looks.get((i, j), 0)
            if n < EMPTY:
                unknown.add(k)
                if (i, j) not in visited and (i, j) not in fresh and (want_unlooked is None or d2 < want_unlooked[0]):
                    want_unlooked = (d2, x, y)
                continue
            w = there[(i, j)] / (n + EMPTY)
            if (i, j) in visited:
                notch[k] = max(notch.get(k, -1), w)
            else:
                raw[k] = max(raw.get(k, -1), w)
                if w > 0 and (i, j) not in seen and (want_best is None or w > want_best[0] + 1e-12
                                                     or (abs(w - want_best[0]) < 1e-12 and d2 < want_best[1])):
                    want_best = (w, d2, x, y, (i, j))
        if current and want_best and want_best[4] != current:
            lo, _ = wilson(there[want_best[4]], looks[want_best[4]])
            _, hi = wilson(there[current], looks[current])
            if lo <= hi:
                cx, cy = (current[0] + 0.5) * S, (current[1] + 0.5) * S
                want_best = (there[current] / (looks[current] + EMPTY), 0, cx, cy, current)
        peak = max(raw.values(), default=0)
        for k in range(1, 13):
            got = ways[k]
            if k in raw:
                w = raw[k] / peak if peak > 0 else 0
                notched = k in notch and notch[k] >= raw[k]
                if got is None or got.unknown or abs(got.w - w) > 1e-9 or bool(got.notched) != notched:
                    problems.append("2 case %d way %d: %s, want w %.3f notched %s" % (case, k, got and dict(got), w, notched))
            elif k in notch:
                if got is None or not got.notched or got.w != 0:
                    problems.append("2 case %d way %d: %s, want notched and 0" % (case, k, got and dict(got)))
            elif k in unknown:
                if got is None or not got.unknown:
                    problems.append("2 case %d way %d: %s, want unknown" % (case, k, got and dict(got)))
            elif got is not None:
                problems.append("2 case %d way %d: %s, want none" % (case, k, dict(got)))
        if (want_best is None) != (best is None) or (best is not None and (abs(best.x - want_best[2]) > 1e-9 or abs(best.y - want_best[3]) > 1e-9)):
            problems.append("3 case %d: best %s, want %s (aimed at %s)" % (case, best and dict(best), want_best, current))
        if (want_unlooked is None) != (unlooked is None) or (unlooked is not None and (abs(unlooked.d2 - want_unlooked[0]) > 1e-9)):
            problems.append("5 case %d: unlooked %s, want %s" % (case, unlooked and dict(unlooked), want_unlooked))
        inside = (pi, pj) in set(squares) and (pi, pj) not in blocked
        if inside != (under is not None) or (under is not None and (under.looks != looks.get((pi, pj), 0)
                                                                     or under.there != there.get((pi, pj), 0)
                                                                     or bool(under.visited) != ((pi, pj) in visited))):
            problems.append("4 case %d: under %s" % (case, under and dict(under)))
        if len(problems) > 8:
            break
    for p in problems:
        print("FAILED:", p)
    print("crown: %s" % ("ok" if not problems else "%d problems" % len(problems)))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
