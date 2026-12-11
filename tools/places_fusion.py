"""Use Harvest's journal and the combat log together: where does a creature live? Offline.

Run each command with python -I tools/guard.py tools/places_fusion.py <command> ...

    tracks   --logs LOGS --prefixes SNAPSHOT.json --data BUILD --out DIR
             every positioned creature line of the frozen log prefixes, with its GUID (the
             session's own unit ID, never a name), the player's own positions and deaths
    journal  --data BUILD --through-chunk CHUNKS/1059.txt --out DIR
             Harvest's edges, path, rungs, lives and kills on the calibrated log clock
    measure  --dir DIR --lives LIVES.csv
             the intersections: pinned undisturbed positions of paired lives, sensor
             calibration per kind, creature movement measured in the log
    score    --dir DIR --truth HOLDOUT.csv --data BUILD --through-chunk CHUNKS/1059.txt --cut DATE ...
             today's Places, logged cells, smoothed log density and the fused method at
             equal size on later days

Coordinates are yards east and south of a UI map's north-west corner (places_truth.frames).
Harvest's x, y are thousandths of that map: east = x * width / 1000, south = y * height / 1000.
The log clock is places_truth.CALIBRATION, the December sync's.
"""
import argparse
import csv
import json
import math
import sys
from bisect import bisect_left
from collections import Counter, defaultdict
from pathlib import Path
from statistics import median

sys.path.insert(0, str(Path(__file__).resolve().parent))
import combatlog
import places_truth as pt

TRACK_FIELDS = ("guid", "npc", "seg", "epoch", "ui", "east", "south", "fight", "role", "event")
OWN_FIELDS = ("seg", "epoch", "ui", "east", "south")


def mine(guid, flags):
    return guid.startswith("Player-") and bool(int(flags, 16) & 1)


def log_lines(lines, maps, seg):
    """Positioned lines of one file: ('track', row), ('own', row), ('death', (guid, t)).

    A segment is one advanced-logging header to the next; a GUID's fight flag says the unit
    took part in an attack with another unit at that very millisecond (places_truth.ATTACK).
    """
    points = defaultdict(list)
    hits = defaultdict(set)

    def finish():
        for guid, rows in points.items():
            npc = int(combatlog.creature_id(guid))
            for t, ui, x, y, role, event in rows:
                frame = maps.get(ui)
                east, south = (round(frame.west - y, 2), round(frame.north - x, 2)) if frame else (None, None)
                yield "track", (guid, npc, seg[0], t, ui, east, south, int(t in hits[guid]), role, event)
        points.clear()
        hits.clear()

    advanced = False
    for raw in lines:
        when, sep, body = raw.partition(b"  ")
        if not sep:
            continue
        event = body.partition(b",")[0].decode("ascii")
        if event == "COMBAT_LOG_VERSION":
            yield from finish()
            seg[0] += 1
            fields = body.rstrip().split(b",")
            advanced = dict(zip(fields[2::2], fields[3::2])).get(b"ADVANCED_LOG_ENABLED") == b"1"
            continue
        if not advanced:
            continue
        if event not in pt.BLOCK and event not in pt.ATTACK and event not in ("UNIT_DIED", "UNIT_DESTROYED"):
            continue
        f = next(csv.reader([body.decode("utf-8", "replace").rstrip()]))
        t = pt.timestamp(when)
        src, dst = f[1], f[5]
        if event in ("UNIT_DIED", "UNIT_DESTROYED"):
            if combatlog.creature_id(dst):
                yield "death", (dst, seg[0], t)
            continue
        if event in pt.ATTACK and src != dst and "0000000000000000" not in (src, dst):
            for guid in (src, dst):
                if combatlog.creature_id(guid):
                    hits[guid].add(t)
        ix = pt.BLOCK.get(event)
        if ix is None or len(f) < ix + 17:
            continue
        owner = f[ix]
        role = "both" if owner == src == dst else "src" if owner == src else "dst" if owner == dst else "other"
        if combatlog.creature_id(owner):
            points[owner].append((t, int(f[ix+16]), float(f[ix+14]), float(f[ix+15]), role, event))
        elif (owner == src and mine(src, f[3])) or (owner == dst and mine(dst, f[7])):
            frame = maps.get(int(f[ix+16]))
            if frame:
                yield "own", (seg[0], t, int(f[ix+16]), round(frame.west - float(f[ix+15]), 2),
                              round(frame.north - float(f[ix+14]), 2))
    yield from finish()


def tracks(args):
    maps = pt.frames(args.data)
    sizes = json.loads(args.prefixes.read_text())
    args.out.mkdir(parents=True, exist_ok=True)
    seg = [0]
    counts = Counter()
    with (args.out/"tracks.csv").open("w", newline="") as tf, (args.out/"own.csv").open("w", newline="") as of, \
            (args.out/"deaths.csv").open("w", newline="") as df:
        tw, ow, dw = csv.writer(tf), csv.writer(of), csv.writer(df)
        tw.writerow(TRACK_FIELDS)
        ow.writerow(OWN_FIELDS)
        dw.writerow(("guid", "seg", "epoch"))
        writers = dict(track=tw, own=ow, death=dw)
        for name, size in sizes.items():
            with (args.logs/name).open("rb") as src:
                if src.seek(0, 2) < size:
                    raise ValueError(f"{name} shorter than snapshot")
                src.seek(0)
                for kind, row in log_lines(pt.prefix(src, size), maps, seg):
                    writers[kind].writerow(row)
                    counts[kind] += 1
            print(name, dict(counts), flush=True)
    print(len(sizes), "files,", seg[0], "segments,", dict(counts))


class Clock:
    """Harvest time on the log clock (the December sync's timing.py, as places_truth.Exposure).

    A row with client ms is exact; a whole-second row takes its scope's interpolated offset
    between ms anchors, else the uptime period's fitted drift.
    """

    def __init__(self):
        self.anchors = defaultdict(lambda: defaultdict(set))

    def anchor(self, scope, at, ms):
        origin = pt.CALIBRATION[at >= pt.BOOT][0]
        self.anchors[scope][at].add(origin + ms/1000 - at)

    def finish(self):
        self.curves = {}
        for scope, anchors in self.anchors.items():
            ts = sorted(anchors)
            self.curves[scope] = ts, [median(anchors[t]) for t in ts]

    def __call__(self, scope, at, ms):
        origin, ref, slope, intercept = pt.CALIBRATION[at >= pt.BOOT]
        if ms is not None:
            return origin + ms/1000
        ts, offsets = self.curves.get(scope, ([], []))
        if ts and ts[0] <= at <= ts[-1]:
            i = bisect_left(ts, at)
            if ts[i] == at:
                return at + offsets[i]
            w = (at-ts[i-1]) / (ts[i]-ts[i-1])
            return at + offsets[i-1]*(1-w) + offsets[i]*w
        return at + (at-ref)*slope + intercept


EDGE_FIELDS = ("scope", "life", "guid", "npc", "ui", "epoch", "exact", "edge", "near", "dead", "loading",
               "east", "south", "alpha", "range", "tap", "combat", "target", "threat", "speed", "runspeed",
               "mine", "reach", "rungs")


def chunk_files(last):
    if not last.is_file() or not last.stem.isdigit() or last.suffix != ".txt":
        raise ValueError("specify the last numbered .txt chunk in the snapshot")
    chunks = sorted((p for p in last.parent.glob("*.txt") if p.stem.isdigit() and int(p.stem) <= int(last.stem)),
                    key=lambda p: int(p.stem))
    for i, p in enumerate(chunks):
        if int(p.stem) != int(chunks[0].stem) + i:
            raise ValueError("archive has a missing chunk")
    return chunks


def flag(v):
    return "" if v is None else int(v)


def journal(args):
    """Edges with the life's GUID, the path and kills, as journal.py joined them for the sync:
    a life number is the UI session's (a login or reload starts a new scope)."""
    import harvest
    maps = pt.frames(args.data)
    clock = Clock()
    recs = []
    scope, reach, rungs_id, rungs = 0, None, 0, {}
    lives = {}
    for p in chunk_files(args.through_chunk):
        began, schema = None, 1
        for line in p.read_text(encoding="utf-8").split("\n"):
            if not line:
                continue
            r = harvest.parse_line(line, schema)
            if r["kind"] == "session":
                began, schema = r.get("time"), r.get("schema") or 1
                if r.get("start") in ("login", "reload"):
                    scope += 1
                reach = r.get("nameplateMaxDistance")
                continue
            if began is None:
                continue
            at = began + r["dt"]
            if r.get("ms") is not None:
                clock.anchor(scope, at, r["ms"])
            kind = r["kind"]
            if kind == "life" and r.get("guid"):
                lives[scope, r["life"]] = r["guid"]
            elif kind == "rungs":
                rungs_id += 1
                rungs[rungs_id] = {row["spell"]: (row["min"], row["max"]) for row in r["rows"] or []}
            elif kind in ("edge", "at", "kill"):
                recs.append((scope, at, reach, rungs_id, r))
    clock.finish()
    args.out.mkdir(parents=True, exist_ok=True)
    with (args.out/"rungs.json").open("w") as f:
        json.dump(rungs, f)
    counts = Counter()
    with (args.out/"edges.csv").open("w", newline="") as ef, (args.out/"path.csv").open("w", newline="") as pf, \
            (args.out/"kills.csv").open("w", newline="") as kf:
        ew, pw, kw = csv.writer(ef), csv.writer(pf), csv.writer(kf)
        ew.writerow(EDGE_FIELDS)
        pw.writerow(("scope", "epoch", "exact", "ui", "east", "south", "as"))
        kw.writerow(("scope", "epoch", "npc", "ui", "east", "south", "late", "group"))
        for scope, at, reach, rid, r in recs:
            frame = maps.get(r.get("map"))
            east = south = None
            if frame and r.get("x") is not None and r.get("y") is not None:
                east, south = round(r["x"]*frame.width/1000, 3), round(r["y"]*frame.height/1000, 3)
            epoch = round(clock(scope, at, r.get("ms")), 3)
            kind = r["kind"]
            counts[kind] += 1
            if kind == "at":
                pw.writerow((scope, epoch, 0, r.get("map"), east, south, r.get("as")))
                continue
            if kind == "kill":
                kw.writerow((scope, epoch, r.get("npc"), r.get("map"), east, south, flag(r.get("late")), r.get("group")))
                continue
            rng = r.get("range")
            rng = "" if rng is None else "|".join(f"{k}:{v}" for k, v in sorted(rng.items())) or "."
            ew.writerow((scope, r.get("life"), lives.get((scope, r.get("life")), ""), r.get("npc"), r.get("map"),
                         epoch, int(r.get("ms") is not None), r.get("edge"), r.get("near"), flag(r.get("dead")),
                         flag(r.get("loading")), east, south, r.get("alpha"), rng, flag(r.get("tap")),
                         flag(r.get("combat")), flag(r.get("target")), r.get("threat"), r.get("speed"),
                         r.get("runspeed"), flag(r.get("mine")), reach, rid))
            if east is not None:
                pw.writerow((scope, epoch, int(r.get("ms") is not None), r.get("map"), east, south, "edge"))
    print(dict(counts), len(set(lives.values())), "lives")


# ---------------------------------------------------------------- loading

def num(v, kind=float):
    return kind(v) if v not in ("", None) else None


class Edge:
    __slots__ = ("scope", "life", "guid", "npc", "ui", "t", "edge", "near", "dead", "loading", "xy", "range",
                 "tap", "combat", "threat", "speed", "runspeed", "mine", "reach", "rungs", "prev", "flips", "blur")

    def calm(self):
        """Undisturbed as Harvest says it (Core.lua's H.Disturbed): out of combat, off the
        player's threat list, not tapped by another, alive, not loading, with a place."""
        return (self.combat == 0 and self.threat == -1 and self.tap != 1 and self.dead != 1
                and self.loading != 1 and self.xy is not None)


def load_edges(folder):
    """Edges by Harvest GUID in time order, each with .prev, the life's previous edge in the
    same plate visit (None after an 'out', a loading edge or a map change)."""
    lives = defaultdict(list)
    with (folder/"edges.csv").open(newline="") as src:
        for r in csv.DictReader(src):
            e = Edge()
            e.scope, e.life, e.guid, e.npc, e.ui = int(r["scope"]), int(r["life"]), r["guid"], int(r["npc"]), num(r["ui"], int)
            e.t, e.edge, e.near = float(r["epoch"]), r["edge"], num(r["near"], int)
            e.dead, e.loading, e.tap, e.combat = (num(r[k], int) for k in ("dead", "loading", "tap", "combat"))
            e.threat, e.mine = num(r["threat"], int), num(r["mine"], int)
            e.speed, e.runspeed, e.reach = num(r["speed"]), num(r["runspeed"]), num(r["reach"])
            e.xy = (float(r["east"]), float(r["south"])) if r["east"] else None
            e.range = None if r["range"] == "" else {} if r["range"] == "." else {
                int(k): int(v) for k, v in (p.split(":") for p in r["range"].split("|"))}
            e.rungs = int(r["rungs"])
            key = e.guid or (e.scope, e.life)
            lives[key].append(e)
    for es in lives.values():
        es.sort(key=lambda e: e.t)
        prev = None
        for e in es:
            e.prev = prev if prev is not None and e.edge != "in" and prev.ui == e.ui else None
            prev = None if e.edge == "out" or e.loading == 1 else e
    return lives


def load_tracks(folder):
    """Log positions by GUID: (t, ui, east, south, fight, seg, event, role), time order, and deaths."""
    tracks = defaultdict(list)
    with (folder/"tracks.csv").open(newline="") as src:
        for r in csv.DictReader(src):
            if r["east"]:
                tracks[r["guid"]].append((float(r["epoch"]), int(r["ui"]), float(r["east"]), float(r["south"]),
                                          r["fight"] == "1", int(r["seg"]), r["event"], r["role"]))
    for v in tracks.values():
        v.sort()
    deaths = defaultdict(list)
    with (folder/"deaths.csv").open(newline="") as src:
        for r in csv.DictReader(src):
            deaths[r["guid"]].append(float(r["epoch"]))
    for v in deaths.values():
        v.sort()
    return tracks, deaths


def load_pairs(lives_csv):
    """The December sync's mutually unique Harvest-to-log life pairs (report.md)."""
    with lives_csv.open(newline="") as src:
        return {r["harvest_guid"]: r["nearby_log_guids"] for r in csv.DictReader(src) if r["status"] == "clean"}


def load_rungs(folder):
    return {int(k): {int(s): tuple(v) for s, v in rows.items()} for k, rows in json.loads((folder/"rungs.json").read_text()).items()}


def bracket(track, t, ui, deaths=()):
    """The log positions just before and after t on map ui in one segment with no death between."""
    i = bisect_left(track, (t,))
    a = next((p for p in reversed(track[max(0, i-50):i]) if p[1] == ui), None)
    b = next((p for p in track[i:i+50] if p[1] == ui), None)
    if a is None or b is None or a[5] != b[5]:
        return None
    if any(a[0] < d < b[0] for d in deaths):
        return None
    return a, b


def interpolate(a, b, t):
    w = (t-a[0]) / (b[0]-a[0]) if b[0] != a[0] else 0.0
    return a[2] + (b[2]-a[2])*w, a[3] + (b[3]-a[3])*w


def quantiles(values, ps=(.1, .5, .9)):
    v = sorted(values)
    return [v[max(0, math.ceil(p*len(v))-1)] if v else None for p in ps]


def robust(values):
    """Median, MAD-scaled sigma and the fraction beyond 3 sigma (the outlier weight, with
    Laplace's rule of succession so that no observed count makes an outlier impossible)."""
    v = sorted(values)
    if not v:
        return None
    mu = median(v)
    s = 1.4826 * median(abs(x - mu) for x in v) if len(v) > 1 else 0.0
    eps = (sum(abs(x - mu) > 3*s for x in v) + 1) / (len(v) + 2)
    return mu, s, eps, len(v)


def shrink(per_kind, pooled):
    """Empirical-Bayes kind means: each kind's median pulled toward the pooled one by the
    between-kind variance of medians (method of moments) against its own sampling variance."""
    mu0, s0 = pooled[0], pooled[1]
    ks = [(k, v) for k, v in per_kind.items() if v[3] >= 2]
    if len(ks) >= 2:
        between = sum((v[0]-mu0)**2 for _, v in ks) / len(ks) - sum((s0**2)*math.pi/2/v[3] for _, v in ks) / len(ks)
    else:
        between = 0.0
    tau2 = max(between, 0.0)
    out = {}
    for k, v in per_kind.items():
        se2 = (s0**2) * math.pi / 2 / v[3]  # variance of a median
        w = tau2 / (tau2 + se2) if tau2 + se2 > 0 else 0.0
        out[k] = (mu0 + w*(v[0]-mu0), v[3])
    return out, tau2


# ---------------------------------------------------------------- the paired intersection

def paired_readings(lives, tracks, deaths, pairs, rungs):
    """Every Harvest edge of a clean pair bracketed by its log twin's positions: the true
    player-to-creature horizontal distance at that edge, with what flipped."""
    rows = []
    for hg, lg in pairs.items():
        tr = tracks.get(lg)
        if not tr:
            continue
        for e in lives.get(hg, []):
            if e.xy is None:
                continue
            br = bracket(tr, e.t, e.ui, deaths.get(lg, ()))
            if not br:
                continue
            a, b = br
            c = interpolate(a, b, e.t)
            rows.append(dict(e=e, hg=hg, lg=lg, c=c, d=math.dist(c, e.xy), gap=b[0]-a[0], a=a, b=b,
                             flips=flips(e, rungs)))
    return rows


def flips(e, rungs):
    """What changed at this edge against the life's previous edge in the visit:
    [('A'|'B', now_inside) ...] for the interaction rings, [('rung', spell, now, min, max)]."""
    out = []
    p = e.prev
    if p is None:
        return out
    if e.near is not None and p.near is not None:
        x = e.near ^ p.near
        if x & 1:
            out.append(("A", bool(e.near & 1)))
        if x & 2:
            out.append(("B", bool(e.near & 2)))
    if e.range and p.range:
        table = rungs.get(e.rungs, {})
        for s, v in e.range.items():
            if s in p.range and p.range[s] != v and s in table:
                out.append(("rung", s, v, *table[s]))
    return out


def station_readings(lives, tracks, rungs):
    """Kinds the log shows standing still: on a map, every attack-free positioned line of
    every GUID of the kind at one exact XY, from two or more GUIDs. Each Harvest edge of
    that kind and map then has a known distance to the station."""
    spots = defaultdict(set)
    guids = defaultdict(set)
    fought = set()
    for g, tr in tracks.items():
        npc = int(g.split("-")[5])
        for p in tr:
            if p[4]:
                fought.add((npc, p[1]))
            else:
                spots[npc, p[1]].add((p[2], p[3]))
                guids[npc, p[1]].add(g)
    stations = {k: next(iter(v)) for k, v in spots.items() if len(v) == 1 and len(guids[k]) >= 2 and k not in fought}
    rows = []
    for es in lives.values():
        for e in es:
            s = stations.get((e.npc, e.ui))
            if s and e.xy is not None:
                rows.append(dict(e=e, c=s, d=math.dist(s, e.xy), gap=0.0, flips=flips(e, rungs)))
    return stations, rows


class Sensors:
    """Calibrated distance sensors, every number measured on paired or station readings."""

    def __init__(self, readings):
        self.samples = defaultdict(list)
        for r in readings:
            e = r["e"]
            for f in r["flips"]:
                if f[0] in ("A", "B"):
                    self.samples[f[0], e.npc].append(r["d"])
                    self.samples[f[0], None].append(r["d"])
                elif f[0] == "rung":
                    _, s, now, lo, hi = f
                    if lo > 0 and abs(r["d"]-lo) < abs(r["d"]-hi):
                        self.samples["rung_min", None].append(lo - r["d"])
                    else:
                        self.samples["rung_max", None].append(r["d"] - hi)
            if e.edge == "in" and e.mine != 1:
                self.samples["in", None].append(r["d"])
            if e.edge == "out" and e.mine != 1:
                self.samples["out", None].append(r["d"])
        self.fit()
        self.violations = Counter()
        for r in readings:
            e = r["e"]
            if e.near is None or any(f[0] in ("A", "B") for f in r["flips"]):
                continue
            for ring, bit in (("A", 1), ("B", 2)):
                mu, s, _ = self.ring(ring, e.npc)
                inside = bool(e.near & bit)
                wrong = r["d"] > mu + 3*s if inside else r["d"] < mu - 3*s
                self.violations[ring, inside, wrong] += 1
        self.state_eps = {}
        for ring in ("A", "B"):
            for inside in (True, False):
                n = self.violations[ring, inside, True] + self.violations[ring, inside, False]
                self.state_eps[ring, inside] = (self.violations[ring, inside, True] + 1) / (n + 2)

    def fit(self):
        self.pooled, self.kinds, self.tau2 = {}, {}, {}
        for ring in ("A", "B"):
            pooled = robust(self.samples[ring, None])
            self.pooled[ring] = pooled
            per = {k: robust(v) for (r, k), v in self.samples.items() if r == ring and k is not None}
            self.kinds[ring], self.tau2[ring] = shrink(per, pooled) if pooled else ({}, 0.0)
        for key in ("rung_max", "rung_min", "in", "out"):
            self.pooled[key] = robust(self.samples[key, None])
        v = sorted(self.samples["in", None])
        self.show = v[max(0, math.ceil(.99*len(v))-1)] if v else 47.0

    def ring(self, ring, npc):
        mu, s, eps, _ = self.pooled[ring]
        k = self.kinds[ring].get(npc)
        return (k[0] if k else mu), s, eps

    def summary(self):
        out = {k: v for k, v in self.pooled.items()}
        out["show_p99"] = self.show
        out["state_eps"] = {f"{r}{'in' if i else 'out'}": v for (r, i), v in self.state_eps.items()}
        out["tau2"] = self.tau2
        return out


# ---------------------------------------------------------------- likelihood on a grid

SQ2PI = math.sqrt(2*math.pi)


def _phi(z):
    from scipy.special import ndtr
    return ndtr(z)


def reading_loglik(e, X, Y, sensors, rungs, flips_now, grid):
    """log P(this edge's state | creature at each grid point): rings A and B (a flip is a
    density at the radius, a steady state a bound), spell rungs, and the plate shown.
    Each factor mixes in its measured outlier weight; the grid's own step adds its variance."""
    import numpy as np
    d = np.hypot(X - e.xy[0], Y - e.xy[1])
    ll = np.zeros_like(d)
    q2 = grid*grid/6.0
    flipped = {f[0] for f in flips_now if f[0] in ("A", "B")}
    if e.near is not None:
        for ring, bit in (("A", 1), ("B", 2)):
            mu, s, eps = sensors.ring(ring, e.npc)
            s = math.sqrt(s*s + q2)
            if ring in flipped:
                ll += np.log((1-eps)*np.exp(-0.5*((d-mu)/s)**2)/(s*SQ2PI) + eps/sensors.show)
            else:
                inside = bool(e.near & bit)
                eps_s = sensors.state_eps[ring, inside]
                p = _phi((mu-d)/s) if inside else _phi((d-mu)/s)
                ll += np.log((1-eps_s)*p + eps_s)
    if e.range:
        table = rungs.get(e.rungs, {})
        mx = sensors.pooled["rung_max"]
        mn = sensors.pooled["rung_min"] or mx
        flipped_rungs = {f[1] for f in flips_now if f[0] == "rung"}
        for spell, v in e.range.items():
            if spell not in table:
                continue
            lo, hi = table[spell]
            s_hi = math.sqrt(mx[1]**2 + q2)
            s_lo = math.sqrt(mn[1]**2 + q2)
            if spell in flipped_rungs:
                dens = np.exp(-0.5*((d-hi-mx[0])/s_hi)**2)/(s_hi*SQ2PI)
                if lo > 0:
                    dens = 0.5*dens + 0.5*np.exp(-0.5*((d-lo+mn[0])/s_lo)**2)/(s_lo*SQ2PI)
                ll += np.log((1-mx[2])*dens + mx[2]/sensors.show)
            else:
                p = _phi((hi + mx[0] - d)/s_hi)
                if lo > 0:
                    p = p * _phi((d - lo + mn[0])/s_lo)
                p = p if v else 1 - p
                ll += np.log((1-mx[2])*p + mx[2])
    if e.edge != "out":
        bound = 75.8 if e.mine == 1 else sensors.show  # targeted plates: the plate probe's run 3
        s = math.sqrt(sensors.pooled["A"][1]**2 + q2)
        ll += np.log(_phi((bound - d)/s) + 1e-12)
    return ll


def radial_kernel(samples, grid, weights=None):
    """A 2D displacement kernel from radial distances, isotropic: each radial bin's mass is
    spread evenly over the grid cells in that annulus."""
    import numpy as np
    r = np.asarray(samples, float)
    w = np.ones_like(r) if weights is None else np.asarray(weights, float)
    rmax = float(r.max()) if len(r) else 0.0
    n = int(math.ceil(rmax/grid)) + 1
    ax = np.arange(-n, n+1) * grid
    X, Y = np.meshgrid(ax, ax, indexing="ij")
    R = np.hypot(X, Y)
    rb = np.floor(R/grid + 0.5).astype(int)
    sb = np.floor(r/grid + 0.5).astype(int)
    mass = np.bincount(sb, weights=w, minlength=rb.max()+1)
    cells = np.bincount(rb.ravel(), minlength=rb.max()+1)
    k = np.where(cells[rb] > 0, mass[rb] / np.maximum(cells[rb], 1), 0.0)
    return k / k.sum()


def convolve(img, kernel):
    from scipy.signal import fftconvolve
    if kernel.shape == (1, 1):
        return img
    out = fftconvolve(img, kernel, mode="same")
    return out.clip(min=0)


def hpd_area(p, grid, mass):
    import numpy as np
    v = np.sort(p.ravel())[::-1]
    c = np.cumsum(v)
    return (int(np.searchsorted(c, mass*c[-1])) + 1) * grid * grid


def hpd_contains(p, i, j, mass):
    """Whether cell (i, j) lies in the highest-density region holding `mass` of p."""
    import numpy as np
    v = np.sort(p.ravel())[::-1]
    c = np.cumsum(v)
    k = int(np.searchsorted(c, mass*c[-1]))
    return bool(p[i, j] >= v[min(k, len(v)-1)])


def visit_of(es, last):
    """The edges of the plate visit holding edge `last` (linked by .prev), in time order."""
    out = [last]
    while out[-1].prev is not None:
        out.append(out[-1].prev)
    return out[::-1]


def posterior(readings, center, half, grid, sensors, rungs, extra=None):
    """Normalized posterior over creature XY on a square window, uniform prior. A reading
    with .blur > 0 (yards the creature could have walked between it and the reference time)
    has its likelihood spread over a disc of that radius."""
    import numpy as np
    # a reading whose walking allowance exceeds the plate's own reach says less than the
    # window already assumes: left out, so the window stays bounded
    readings = [e for e in readings if (getattr(e, "blur", 0) or 0) <= sensors.show] or readings[-1:]
    if (getattr(readings[0], "blur", 0) or 0) > sensors.show:
        readings[0].blur = sensors.show
    half += max((getattr(e, "blur", 0) or 0) for e in readings)
    n = int(math.ceil(half/grid))
    ax = np.arange(-n, n+1) * grid
    X, Y = np.meshgrid(center[0] + ax, center[1] + ax, indexing="ij")
    ll = np.zeros_like(X)
    for e in readings:
        li = reading_loglik(e, X, Y, sensors, rungs, e.flips, grid)
        rho = getattr(e, "blur", 0) or 0
        if rho >= grid:
            m = li.max()
            k = int(rho/grid)
            kx = np.arange(-k, k+1)
            disc = (np.hypot(*np.meshgrid(kx, kx, indexing="ij")) <= rho/grid).astype(float)
            li = np.log(convolve(np.exp(li - m), disc/disc.sum()) + 1e-300) + m
        ll += li
    if extra is not None:
        ll += extra(X, Y)
    ll -= ll.max()
    p = np.exp(ll)
    return X, Y, p / p.sum()


WALK = 2.51  # median positive calm GetUnitSpeed, yd/s (measurements.json movement_harvest_speed)
MOVING = 23993 / 78546  # calm edges with a positive GetUnitSpeed, the same source


def set_blur(visit, t_ref):
    """Each reading's walking allowance to t_ref: the fastest speed Harvest read on the
    creature between them, and never less than a calm creature's expected speed (the
    moving fraction of calm edges times the walking speed), times the time apart. Speeds
    read only at edges miss a walk begun and ended between two of them."""
    for e in visit:
        lo, hi = sorted((e.t, t_ref))
        known = [x.speed for x in visit if lo <= x.t <= hi and x.speed is not None]
        e.blur = max(known + [WALK*MOVING]) * (hi - lo)


def map_point(X, Y, p):
    import numpy as np
    i, j = np.unravel_index(np.argmax(p), p.shape)
    return float(X[i, j]), float(Y[i, j])


def region_check(paired, lives, sensors, rungs, grid=0.5, max_gap=2.0):
    """Harvest's own region for a plate visit against the log's position of the same creature
    at a reading inside that visit (bracketed by log positions at most max_gap apart, the log
    showing no attack at either end): is the truth inside the 50% and 90% regions?"""
    import numpy as np
    out = []
    seen = set()
    for r in paired:
        e = r["e"]
        if r["gap"] > max_gap or r["a"][4] or r["b"][4] or not e.calm():
            continue
        es = lives[r["hg"]]
        visit = [x for x in visit_of(es, e) if x.calm()]
        tail = e
        while True:  # the visit's later calm edges belong to the same visit
            nxt = next((x for x in es if x.prev is tail), None)
            if nxt is None:
                break
            if nxt.calm():
                visit.append(nxt)
            tail = nxt
        key = (r["hg"], visit[0].t)
        if key in seen:
            continue
        seen.add(key)
        for x in visit:
            x.flips = flips(x, rungs)
        X, Y, p = posterior(visit, e.xy, sensors.show + 2*grid, grid, sensors, rungs)
        i, j = np.unravel_index(np.argmin(np.hypot(X-r["c"][0], Y-r["c"][1])), X.shape)
        mx, my = float((p*X).sum()), float((p*Y).sum())
        out.append(dict(harvest_guid=r["hg"], npc=e.npc, readings=len(visit), visit_s=round(visit[-1].t-visit[0].t, 3),
                        ring_flips=sum(f[0] in ("A", "B") for x in visit for f in x.flips),
                        in50=int(hpd_contains(p, i, j, .5)), in90=int(hpd_contains(p, i, j, .9)),
                        area50=hpd_area(p, grid, .5), area90=hpd_area(p, grid, .9),
                        error_yd=round(math.dist((mx, my), r["c"]), 2), gap_s=round(r["gap"], 3)))
    return out


def runspeed_of(es, fallback):
    v = [e.runspeed for e in es if e.runspeed]
    return median(v) if v else fallback


def pin_lives(lives, tracks, deaths, pairs, sensors, rungs, grid=0.5):
    """Each paired life's undisturbed place just before the pull: its last calm plate visit's
    readings, limited to what it could reach by its first logged position at its own run
    speed (Harvest's GetUnitSpeed) in the time between. Also the same readings alone."""
    import numpy as np
    pooled_run = median(e.runspeed for es in lives.values() for e in es if e.runspeed)
    out = []
    for hg, lg in pairs.items():
        tr = tracks.get(lg)
        es = lives.get(hg, [])
        if not tr or not es:
            continue
        t0, ui, x0, y0 = tr[0][:4]
        calm = [e for e in es if e.calm() and e.t < t0 and e.ui == ui]
        if not calm:
            continue
        visit = [e for e in visit_of(es, calm[-1]) if e.calm()]
        for e in visit:
            e.flips = flips(e, rungs)
        dt = t0 - calm[-1].t
        run = runspeed_of(es, pooled_run)
        reach = run * dt
        last = calm[-1].xy
        half = sensors.show + 2*grid
        set_blur(visit, t0)
        Xh, Yh, at_hit = posterior(visit, last, half, grid, sensors, rungs)
        set_blur(visit, calm[-1].t)
        X, Y, alone = posterior(visit, last, half, grid, sensors, rungs)
        mask = np.hypot(X - x0, Y - y0) <= reach + grid
        p = alone * mask
        if p.sum() <= 0:
            status = "unreachable"
            p = alone
        else:
            status = "pinned"
            p = p / p.sum()
        mx, my = float((p*X).sum()), float((p*Y).sum())
        amx, amy = float((alone*X).sum()), float((alone*Y).sum())
        ii, jj = np.unravel_index(np.argmin(np.hypot(Xh-x0, Yh-y0)), Xh.shape)
        px, py = map_point(X, Y, p)
        hx, hy = map_point(Xh, Yh, at_hit)
        out.append(dict(
            harvest_guid=hg, log_guid=lg, npc=calm[-1].npc, ui=ui, t_calm=round(calm[-1].t, 3), t_log=round(t0, 3),
            lead_s=round(dt, 3), run_speed=run, reach_yd=round(reach, 2), readings=len(visit),
            visit_s=round(visit[-1].t - visit[0].t, 3),
            ring_flips=sum(f[0] in ("A", "B") for e in visit for f in e.flips),
            rung_flips=sum(f[0] == "rung" for e in visit for f in e.flips),
            first_log_fight=int(tr[0][4]), first_event=tr[0][6], first_role=tr[0][7], status=status,
            east=round(mx, 2), south=round(my, 2),
            area50=hpd_area(p, grid, .5), area90=hpd_area(p, grid, .9),
            alone_area50=hpd_area(alone, grid, .5), alone_area90=hpd_area(alone, grid, .9),
            alone_east=round(amx, 2), alone_south=round(amy, 2), map_east=round(px, 2), map_south=round(py, 2),
            first_log_in_alone90=int(hpd_contains(at_hit, ii, jj, .9)), first_log_in_alone50=int(hpd_contains(at_hit, ii, jj, .5)),
            alone_map_to_first_log=round(math.dist((hx, hy), (x0, y0)), 2),
            alone_mean_to_first_log=round(float((at_hit*np.hypot(Xh-x0, Yh-y0)).sum()), 2),
            pin_to_first_log=round(float((p*np.hypot(X-x0, Y-y0)).sum()), 2),
            p=p if status == "pinned" else None, X0=float(X[0, 0]), Y0=float(Y[0, 0]), first_log=(x0, y0)))
    return out


# ---------------------------------------------------------------- movement in the log

LAGS = (0, 2, 10, 30, 120, 600, 3600, math.inf)


def pieces(tracks, deaths):
    """Each GUID's positions cut at segment, map and death: one stretch of one life."""
    for g, tr in tracks.items():
        ds = deaths.get(g, [])
        cur, key = [], None
        for p in tr:
            k = (p[5], p[1], bisect_left(ds, p[0]))
            if k != key and cur:
                yield g, cur, key[2] < len(ds)
                cur = []
            key = k
            cur.append(p)
        if cur:
            yield g, cur, key[2] < len(ds)


def lag_bin(dt):
    return next(i for i in range(len(LAGS)-1) if LAGS[i] <= dt < LAGS[i+1])


def movement(tracks, deaths, cut=math.inf):
    """The log's creature model: calm steps, pauses, displacement over elapsed time, spread
    round a stretch's median place; and in fights the chase, its speed, and the walk home.
    Calm is the part of a stretch before its first attack line. Only positions before cut."""
    calm_steps, moving, zero = 0, [], 0
    disp = defaultdict(list)       # lag bin -> (displacement, weight)
    spread = []                    # (distance from stretch median, weight)
    extents = defaultdict(list)
    chase, fight_speed, return_home, kinds_calm, kinds_fight = [], [], [], Counter(), Counter()
    stretches = Counter()
    for g, ps, died in pieces(tracks, deaths):
        ps = [p for p in ps if p[0] < cut]
        if not ps:
            continue
        npc = g.split("-")[5]
        fi = next((i for i, p in enumerate(ps) if p[4]), len(ps))
        calm, fight = ps[:fi], ps[fi:]
        stretches["all"] += 1
        if len(calm) >= 2:
            stretches["calm"] += 1
            kinds_calm[npc] += 1
            for a, b in zip(calm, calm[1:]):
                if b[0] > a[0]:
                    calm_steps += 1
                    dd = math.dist(a[2:4], b[2:4])
                    if dd < 0.01:
                        zero += 1
                    else:
                        moving.append(dd/(b[0]-a[0]))
            sub = calm[::max(1, len(calm)//150)]
            pairs = defaultdict(list)
            for i, a in enumerate(sub):
                for b in sub[i+1:]:
                    pairs[lag_bin(b[0]-a[0])].append(math.dist(a[2:4], b[2:4]))
            for k, v in pairs.items():
                disp[k].extend((x, 1/len(v)) for x in v)
            xs, ys = sorted(p[2] for p in calm), sorted(p[3] for p in calm)
            m = (median(xs), median(ys))
            spread.extend((math.dist(m, p[2:4]), 1/len(calm)) for p in calm)
            extents[lag_bin(calm[-1][0]-calm[0][0])].append(max(math.dist(m, p[2:4]) for p in calm))
        if fight:
            stretches["fight"] += 1
            kinds_fight[npc] += 1
            start = fight[0][2:4]
            far = max(math.dist(start, p[2:4]) for p in fight)
            last_attack = max(i for i, p in enumerate(fight) if p[4])
            chase.append((far, fight[last_attack][0]-fight[0][0], died))
            for a, b in zip(fight, fight[1:]):
                if b[0] - a[0] >= 0.5 and a[4] and b[4]:
                    dd = math.dist(a[2:4], b[2:4])
                    if dd >= 0.01:
                        fight_speed.append(dd/(b[0]-a[0]))
            after = fight[last_attack+1:]
            if after and not died:
                end = fight[last_attack]
                home = calm[0][2:4] if calm else start
                tail = after[-1]
                walk = [math.dist(a[2:4], b[2:4])/(b[0]-a[0]) for a, b in zip([end]+after, after) if b[0]-a[0] >= 0.5]
                return_home.append(dict(from_home=math.dist(end[2:4], home), final_from_home=math.dist(tail[2:4], home),
                                        seconds=tail[0]-end[0], speeds=walk, had_calm=bool(calm)))
    return dict(calm_steps=calm_steps, zero=zero, moving=moving, disp=disp, spread=spread, extents=extents,
                chase=chase, fight_speed=fight_speed, return_home=return_home, stretches=stretches,
                kinds_calm=kinds_calm, kinds_fight=kinds_fight)


def weighted_quantiles(pairs, ps=(.1, .5, .9)):
    v = sorted(pairs)
    total = sum(w for _, w in v)
    out, acc, i = [], 0.0, 0
    for p in ps:
        while i < len(v) and acc + v[i][1] < p*total - 1e-12:
            acc += v[i][1]
            i += 1
        out.append(v[min(i, len(v)-1)][0] if v else None)
    return out


# ---------------------------------------------------------------- Harvest visits, lag, homes

def load_path(folder):
    """The player's exact-ms positions by scope (every edge's), time order."""
    by = defaultdict(list)
    with (folder/"path.csv").open(newline="") as src:
        for r in csv.DictReader(src):
            if r["east"] and r["exact"] == "1":
                by[int(r["scope"])].append((float(r["epoch"]), int(r["ui"]), float(r["east"]), float(r["south"])))
    for v in by.values():
        v.sort()
    return by


def player_velocity(path, scope, t, ui, window=1.0):
    seq = path.get(scope, [])
    i = bisect_left(seq, (t,))
    a = next((p for p in reversed(seq[max(0, i-40):i]) if p[0] < t and p[1] == ui), None)
    b = next((p for p in seq[i:i+40] if p[0] > t and p[1] == ui), None)
    if a is None or b is None or b[0] - a[0] > 2*window:
        return None
    return (b[2]-a[2])/(b[0]-a[0]), (b[3]-a[3])/(b[0]-a[0])


def lag_fit(rows, sensors, path, kinds=("A", "B")):
    """Signed ring residual against the radial relative speed at the edge: an edge written a
    lag u after the true crossing reads R + v_r * u, so the slope through the origin is the
    mean lag. Creature velocity from the log bracket (zero at a station)."""
    pts = []
    for r in rows:
        e = r["e"]
        for f in r["flips"]:
            if f[0] not in kinds:
                continue
            mu, s, _ = sensors.ring(f[0], e.npc)
            if abs(r["d"] - mu) > 3*s:
                continue
            vp = player_velocity(path, e.scope, e.t, e.ui)
            if vp is None:
                continue
            if r.get("a") is not None and r["gap"] > 0:
                a, b = r["a"], r["b"]
                vc = ((b[2]-a[2])/r["gap"], (b[3]-a[3])/r["gap"])
            else:
                vc = (0.0, 0.0)
            ux, uy = e.xy[0]-r["c"][0], e.xy[1]-r["c"][1]
            n = math.hypot(ux, uy)
            vr = ((vp[0]-vc[0])*ux + (vp[1]-vc[1])*uy) / n
            pts.append((vr, r["d"] - mu))
    return pts


def slope(pts):
    sxx = sum(v*v for v, _ in pts)
    return sum(v*y for v, y in pts) / sxx if sxx else None


def bootstrap(pts, stat, n=2000, seed=1):
    import random
    rnd = random.Random(seed)
    vals = sorted(stat([pts[rnd.randrange(len(pts))] for _ in pts]) for _ in range(n)) if pts else []
    return (vals[int(.025*n)], vals[int(.975*n)-1]) if vals else (None, None)


def calm_visits(es):
    """A life's calm runs: edges of one plate visit (linked by .prev) between disturbances."""
    run = []
    for e in es:
        if e.prev is None or not e.calm():
            if run:
                yield run
            run = []
        if e.calm():
            run.append(e)
    if run:
        yield run


def visit_posterior(visit, sensors, rungs, grid):
    xs, ys = [e.xy[0] for e in visit], [e.xy[1] for e in visit]
    center = ((min(xs)+max(xs))/2, (min(ys)+max(ys))/2)
    half = max(max(xs)-min(xs), max(ys)-min(ys))/2 + max([sensors.show] + [75.8 for e in visit if e.mine == 1]) + 2*grid
    return posterior(visit, center, half, grid, sensors, rungs)


def cell_mass(X, Y, p, step):
    """A posterior's mass on the map's step-yard cells, keeping 99.9% of it."""
    import numpy as np
    i = np.floor(X/step).astype(np.int64)
    j = np.floor(Y/step).astype(np.int64)
    i0, j0 = int(i.min()), int(j.min())
    w = int(j.max()) - j0 + 1
    flat = (i - i0) * w + (j - j0)
    mass = np.bincount(flat.ravel(), weights=p.ravel())
    order = np.argsort(mass)[::-1]
    keep = order[:int(np.searchsorted(np.cumsum(mass[order]), 0.999)) + 1]
    return {(int(k // w) + i0, int(k % w) + j0): float(mass[k]) for k in keep if mass[k] > 0}


def visit_posteriors(lives, sensors, rungs, grid=1.0, cut=math.inf, step=4, want=None):
    """Every Harvest life's calm visits before cut as regions: summary and, for (npc, ui)
    pairs in want (all when None), the mass on step-yard cells."""
    import numpy as np
    out = []
    for key, es in lives.items():
        for visit in calm_visits(es):
            visit = [e for e in visit if e.t < cut]
            if not visit:
                continue
            for e in visit:
                e.flips = flips(e, rungs)
            ref = next((e.t for e in visit if any(f[0] in ("A", "B") for f in e.flips)), visit[-1].t)
            set_blur(visit, ref)
            X, Y, p = visit_posterior(visit, sensors, rungs, grid)
            pair = (visit[0].npc, visit[0].ui)
            a90 = hpd_area(p, grid, .9)
            mpx, mpy = map_point(X, Y, p)
            row = dict(life=key, npc=pair[0], ui=pair[1], t0=visit[0].t, t1=visit[-1].t, t_ref=ref, readings=len(visit),
                       ring_flips=sum(f[0] in ("A", "B") for e in visit for f in e.flips),
                       rung_flips=sum(f[0] == "rung" for e in visit for f in e.flips),
                       moving=sum(1 for e in visit if e.speed), walk_yd=round(max(e.blur for e in visit), 2),
                       east=float((p*X).sum()), south=float((p*Y).sum()), map_east=mpx, map_south=mpy,
                       area50=hpd_area(p, grid, .5), area90=a90, r90=math.sqrt(a90/math.pi))
            if want is None or pair in want:
                row["cells"] = cell_mass(X, Y, p, step)
            out.append(row)
    return out


def drags(pins, tracks, deaths):
    """How far and how fast a pull moved each pinned creature, from the log after its pin."""
    out = []
    for p in pins:
        tr = tracks[p["log_guid"]]
        ds = [d for d in deaths.get(p["log_guid"], []) if d >= p["t_log"]]
        end = ds[0] if ds else math.inf
        pin = (p["east"], p["south"])
        after = [q for q in tr if p["t_log"] <= q[0] <= end and q[1] == p["ui"]]
        if not after:
            continue
        far = max(math.dist(pin, q[2:4]) for q in after)
        out.append(dict(harvest_guid=p["harvest_guid"], npc=p["npc"], first=p["pin_to_first_log"],
                        first_speed=p["pin_to_first_log"]/p["lead_s"] if p["lead_s"] > 0 else None,
                        farthest=far, last=math.dist(pin, after[-1][2:4]), died=int(bool(ds)),
                        seconds=after[-1][0]-after[0][0]))
    return out


def homes(points, ex="map_east", sy="map_south"):
    """Distance from each point to the nearest point of another life of the same kind and map."""
    import numpy as np
    by = defaultdict(list)
    for q in points:
        by[q["npc"], q["ui"]].append(q)
    out = []
    for (npc, ui), qs in by.items():
        if len(qs) < 2:
            continue
        xy = np.array([(q[ex], q[sy]) for q in qs])
        lives_ = [q["life"] for q in qs]
        for i, q in enumerate(qs):
            d = np.hypot(*(xy - xy[i]).T)
            other = [d[j] for j in range(len(qs)) if lives_[j] != lives_[i]]
            if other:
                j = min(range(len(qs)), key=lambda j: d[j] if lives_[j] != lives_[i] else math.inf)
                out.append(dict(npc=npc, ui=ui, life=q["life"], nearest=float(d[j]), r90=q["r90"], other_r90=qs[j]["r90"]))
    return out


def write_csv(path, rows, fields=None):
    rows = list(rows)
    fields = fields or (list(rows[0]) if rows else [])
    with path.open("w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=fields, extrasaction="ignore")
        w.writeheader()
        w.writerows(rows)


def q(values, ps=(.1, .25, .5, .75, .9)):
    return [None if v is None else round(v, 3) for v in quantiles([v for v in values if v is not None], ps)]


def measure(args):
    """The three intersections, every quantity with its count."""
    folder = args.dir
    lives = load_edges(folder)
    tracks, deaths = load_tracks(folder)
    pairs = load_pairs(args.lives)
    rungs = load_rungs(folder)
    path = load_path(folder)
    report = {}
    paired = paired_readings(lives, tracks, deaths, pairs, rungs)
    stations, station_rows = station_readings(lives, tracks, rungs)
    usable = [r for r in paired if r["gap"] <= 10]
    sensors = Sensors(usable + station_rows)
    report["calibration"] = dict(
        paired_edges_bracketed=len(paired), paired_edges_gap10=len(usable), paired_lives=len({r["hg"] for r in usable}),
        stations=len(stations), station_edges=len(station_rows), station_kinds=sorted({k[0] for k in stations}),
        combined=sensors.summary(), paired_only=Sensors(usable).summary(), station_only=Sensors(station_rows).summary())
    by_gap = {}
    for lo, hi in ((0, 1), (1, 2), (2, 10), (10, math.inf)):
        sel = [r for r in paired if lo < r["gap"] <= hi or (lo == 0 and r["gap"] == 0)]
        by_gap[f"{lo}-{hi}"] = {k: q([r["d"] for r in sel if any(f[0] == k for f in r["flips"])]) + [
            sum(any(f[0] == k for f in r["flips"]) for r in sel)] for k in ("A", "B")}
    report["calibration"]["paired_ring_by_bracket_gap"] = by_gap
    kinds_rows = []
    for ring in ("A", "B"):
        for (rg, k), v in sorted(sensors.samples.items(), key=lambda kv: str(kv[0])):
            if rg != ring or k is None:
                continue
            raw = robust(v)
            kinds_rows.append(dict(ring=ring, npc=k, n=raw[3], median=round(raw[0], 3), sigma=round(raw[1], 3),
                                   p10=q(v)[0], p90=q(v)[4], shrunk=round(sensors.kinds[ring][k][0], 3),
                                   paired=sum(1 for r in usable if r["e"].npc == k and any(f[0] == ring for f in r["flips"])),
                                   station=sum(1 for r in station_rows if r["e"].npc == k and any(f[0] == ring for f in r["flips"]))))
    write_csv(folder/"calibration-kinds.csv", kinds_rows)
    lag = {}
    for label, rows in (("paired", [r for r in paired if r["gap"] <= 2]), ("station", station_rows)):
        pts = lag_fit(rows, sensors, path)
        lag[label] = dict(n=len(pts), lag_s=slope(pts), ci95=bootstrap(pts, slope),
                          radial_speed=q([abs(v) for v, _ in pts]))
    report["calibration"]["poll_lag"] = lag
    plates = {}
    for label, rows in (("paired", usable), ("station", station_rows)):
        for edge in ("in", "out"):
            v = [r["d"] for r in rows if r["e"].edge == edge and r["e"].mine != 1]
            plates[f"{label}_{edge}"] = q(v, (.05, .1, .25, .5, .75, .9, .95, .99)) + [len(v)]
            v = [r["d"] for r in rows if r["e"].edge == edge and r["e"].mine == 1]
            plates[f"{label}_{edge}_target"] = q(v, (.1, .5, .9, .99)) + [len(v)]
    report["calibration"]["plates"] = plates
    print("calibrated", flush=True)

    pins = pin_lives(lives, tracks, deaths, pairs, sensors, rungs)
    for p in pins:
        p["r90"] = math.sqrt(p["area90"]/math.pi)
        p["alone_r90"] = math.sqrt(p["alone_area90"]/math.pi)
        p["life"] = p["harvest_guid"]
    fields = [k for k in pins[0] if k not in ("p", "X0", "Y0", "first_log")]
    write_csv(folder/"pins.csv", pins, fields)
    ranged = [p for p in pins if p["first_role"] == "dst" and p["first_event"] in ("SPELL_DAMAGE", "RANGE_DAMAGE", "SPELL_PERIODIC_DAMAGE")]
    report["pins"] = dict(
        paired=len(pairs), with_calm_readings=len(pins), with_ring_flip=sum(p["ring_flips"] > 0 for p in pins),
        area50=q(p["area50"] for p in pins), area90=q(p["area90"] for p in pins), r90=q(p["r90"] for p in pins),
        alone_area90=q(p["alone_area90"] for p in pins), alone_r90=q(p["alone_r90"] for p in pins),
        readings=q(p["readings"] for p in pins), lead_s=q(p["lead_s"] for p in pins), reach_yd=q(p["reach_yd"] for p in pins),
        pin_to_first_log=q(p["pin_to_first_log"] for p in pins),
        first_log_events=Counter(f"{p['first_event']}:{p['first_role']}" for p in pins).most_common(8),
        ranged_first_hit=dict(n=len(ranged), alone_map_to_hit=q(p["alone_map_to_first_log"] for p in ranged),
                              alone_expected_to_hit=q(p["alone_mean_to_first_log"] for p in ranged),
                              hit_in_alone50=sum(p["first_log_in_alone50"] for p in ranged),
                              hit_in_alone90=sum(p["first_log_in_alone90"] for p in ranged),
                              ring_flip=dict(n=sum(1 for p in ranged if p["ring_flips"]),
                                             in50=sum(p["first_log_in_alone50"] for p in ranged if p["ring_flips"]),
                                             in90=sum(p["first_log_in_alone90"] for p in ranged if p["ring_flips"]),
                                             map_to_hit=q(p["alone_map_to_first_log"] for p in ranged if p["ring_flips"]))),
        all_first_log=dict(in50=sum(p["first_log_in_alone50"] for p in pins), in90=sum(p["first_log_in_alone90"] for p in pins)),
        by_flip={lab: dict(n=len(s), r90=q(p["r90"] for p in s), alone_r90=q(p["alone_r90"] for p in s))
                 for lab, s in (("ring flip", [p for p in pins if p["ring_flips"]]),
                                ("rung flip only", [p for p in pins if not p["ring_flips"] and p["rung_flips"]]),
                                ("no flip", [p for p in pins if not p["ring_flips"] and not p["rung_flips"]]))})
    dr = drags(pins, tracks, deaths)
    write_csv(folder/"drags.csv", dr)
    report["drag"] = dict(n=len(dr), to_first_log=q(d["first"] for d in dr), first_speed=q(d["first_speed"] for d in dr),
                          farthest=q(d["farthest"] for d in dr), last=q(d["last"] for d in dr), died=sum(d["died"] for d in dr),
                          seconds=q(d["seconds"] for d in dr),
                          harvest_runspeed=Counter(e.runspeed for es in lives.values() for e in es if e.runspeed).most_common(5))
    ph = homes([p for p in pins])
    report["homes_pins"] = dict(n=len(ph), nearest=q(h["nearest"] for h in ph),
                                within_both_r90=sum(h["nearest"] <= h["r90"] + h["other_r90"] for h in ph))
    print("pinned", flush=True)

    mv = movement(tracks, deaths)
    report["movement_log"] = dict(
        stretches=dict(mv["stretches"]), calm_steps=mv["calm_steps"], still_steps=mv["zero"],
        moving_step_speed=q(mv["moving"], (.1, .25, .5, .75, .9, .99)),
        displacement_by_lag={f"{LAGS[k]}-{LAGS[k+1]}s": [len(v)] + [round(x, 2) for x in weighted_quantiles(v, (.5, .75, .9, .95, .99))]
                             for k, v in sorted(mv["disp"].items())},
        spread_from_stretch_median=[round(x, 2) for x in weighted_quantiles(mv["spread"], (.5, .75, .9, .95, .99))],
        extent_by_span={f"{LAGS[k]}-{LAGS[k+1]}s": [len(v)] + q(v, (.5, .75, .9, .99)) for k, v in sorted(mv["extents"].items())},
        calm_kinds=len(mv["kinds_calm"]), top_calm_kinds=mv["kinds_calm"].most_common(10),
        chase_farthest=q([c[0] for c in mv["chase"]], (.1, .25, .5, .75, .9, .99)), chase_n=len(mv["chase"]),
        fight_step_speed=q(mv["fight_speed"], (.1, .5, .9, .99)), fight_steps=len(mv["fight_speed"]),
        resets=dict(n=len(mv["return_home"]), from_home_at_last_attack=q(r["from_home"] for r in mv["return_home"]),
                    final_from_home=q(r["final_from_home"] for r in mv["return_home"]),
                    walk_speed=q(s for r in mv["return_home"] for s in r["speeds"]),
                    seconds=q(r["seconds"] for r in mv["return_home"])))
    calm_speed = [e.speed for es in lives.values() for e in es if e.calm() and e.speed is not None]
    report["movement_harvest_speed"] = dict(n=len(calm_speed), moving=sum(s > 0 for s in calm_speed),
                                            moving_speed=q(s for s in calm_speed if s > 0))
    print("movement", flush=True)

    vis = visit_posteriors(lives, sensors, rungs, want=set())
    write_csv(folder/"visits.csv", ({k: v for k, v in r.items() if k != "cells"} for r in vis))
    by_life = defaultdict(list)
    for r in vis:
        by_life[r["life"]].append(r)
    disp = defaultdict(list)
    for life, rs in by_life.items():
        good = [r for r in rs if r["r90"] <= 5]
        npairs = len(good)*(len(good)-1)//2
        for i, a in enumerate(good):
            for b in good[i+1:]:
                disp[lag_bin(b["t_ref"] - a["t_ref"])].append((math.dist((a["map_east"], a["map_south"]), (b["map_east"], b["map_south"])), 1/npairs))
    tight = [r for r in vis if r["r90"] <= 5]
    vh = homes([dict(r, life=str(r["life"])) for r in tight])
    report["harvest_visits"] = dict(
        visits=len(vis), lives=len(by_life), r90=q(r["r90"] for r in vis), area90=q(r["area90"] for r in vis),
        with_ring_flip=sum(r["ring_flips"] > 0 for r in vis), tight_r90_le5=len(tight),
        same_life_displacement_by_lag={f"{LAGS[k]}-{LAGS[k+1]}s": [len(v)] + [round(x, 2) for x in weighted_quantiles(v, (.5, .75, .9, .95, .99))]
                                       for k, v in sorted(disp.items())},
        homes_tight=dict(n=len(vh), nearest_other_life=q(h["nearest"] for h in vh),
                         within_both_r90=sum(h["nearest"] <= h["r90"] + h["other_r90"] for h in vh)))
    print("visits", flush=True)
    with (folder/"measurements.json").open("w") as f:
        json.dump(report, f, indent=1, default=str)
    print(json.dumps(report, indent=1, default=str))


# ---------------------------------------------------------------- the holdout at equal size

ZONE_HOURS = -6
SIZES = (1, 2, 5, 10)
SAMPLES = ("calm", "start", "all")


def day_of(t):
    from datetime import datetime, timedelta, timezone
    return datetime.fromtimestamp(t, timezone(timedelta(hours=ZONE_HOURS))).date().isoformat()


def load_truth(truth, cut, step):
    """Held-out lines at or after cut: per (npc, ui) per day per sample, lines per cell."""
    test = defaultdict(lambda: defaultdict(lambda: {s: Counter() for s in SAMPLES}))
    with truth.open(newline="") as src:
        for r in csv.DictReader(src):
            t = float(r["epoch"])
            if t < cut or not r["east"]:
                continue
            c = pt.cell(float(r["east"]), float(r["south"]), step)
            d = test[int(r["npc"]), int(r["map"])][day_of(t)]
            d["all"][c] += 1
            if r["attack_free_segment"] == "1":
                d["calm"][c] += 1
            if r["fight_start"] == "1":
                d["start"][c] += 1
    return test


def cut_tracks(tracks, deaths, cut):
    tr = {g: [p for p in v if p[0] < cut] for g, v in tracks.items()}
    return {g: v for g, v in tr.items() if v}, {g: [d for d in v if d < cut] for g, v in deaths.items()}


def cut_lives(lives, cut):
    out = {}
    for k, es in lives.items():
        es = [e for e in es if e.t < cut]
        if es:
            out[k] = es
    return out


class Dense:
    """A pair's mass on step-yard cells as a dense array over a box, for convolution."""

    def __init__(self, cells, pad):
        import numpy as np
        ks = list(cells)
        self.i0 = min(i for i, _ in ks) - pad
        self.j0 = min(j for _, j in ks) - pad
        w = max(i for i, _ in ks) - self.i0 + pad + 1
        h = max(j for _, j in ks) - self.j0 + pad + 1
        self.a = np.zeros((w, h))
        for (i, j), m in cells.items():
            self.a[i - self.i0, j - self.j0] += m

    def cells(self, a=None):
        import numpy as np
        a = self.a if a is None else a
        nz = np.nonzero(a > a.max()*1e-9) if a.max() > 0 else ((), ())
        return {(int(i) + self.i0, int(j) + self.j0): float(a[i, j]) for i, j in zip(*nz)}


def add(into, cells, w):
    for c, m in cells.items():
        into[c] += w*m


def fused_maps(pairs_wanted, vis, pins, ltracks, paired_log, K, C, step):
    """Each wanted pair's predicted calm and fight-start mass on cells: every life one unit.

    Harvest-only lives spread their unit over their calm visits' regions; a paired life
    uses its pin; an unpaired log life its attack-free positions, or the start of its first
    fight carried back by the measured chase. Calm = (homes) * K, starts = (homes) * K * C,
    where a logged fight start already is a start (* K only)."""
    pinned = {p["harvest_guid"] for p in pins}
    home = defaultdict(Counter)
    starts = defaultdict(Counter)
    by_life = defaultdict(list)
    for r in vis:
        if (r["npc"], r["ui"]) in pairs_wanted and r["life"] not in pinned:
            by_life[r["life"]].append(r)
    for life, rs in by_life.items():
        for r in rs:
            add(home[r["npc"], r["ui"]], r["cells"], 1/len(rs))
    for p in pins:
        pair = (p["npc"], p["ui"])
        if pair in pairs_wanted:
            add(home[pair], p["cells"], 1.0)
    for g, tr in ltracks.items():
        if g in paired_log:
            continue
        npc = int(g.split("-")[5])
        by_ui = defaultdict(list)
        for p in tr:
            by_ui[p[1]].append(p)
        for ui, ps in by_ui.items():
            if (npc, ui) not in pairs_wanted:
                continue
            calm = [p for p in ps if not p[4]]
            fight_starts = [p for i, p in enumerate(ps) if p[4] and (i == 0 or not ps[i-1][4] or ps[i-1][5] != p[5])]
            if calm and not fight_starts:
                add(home[npc, ui], Counter(pt.cell(p[2], p[3], step) for p in calm), 1/len(calm))
            elif fight_starts:
                x0 = fight_starts[0]
                starts[npc, ui][pt.cell(x0[2], x0[3], step)] += 1.0
    out = {}
    for pair in pairs_wanted:
        h, s = home.get(pair, Counter()), starts.get(pair, Counter())
        if not h and not s:
            continue
        pad = max(K.shape[0], C.shape[0])
        dense = Dense(h + s, pad)
        import numpy as np
        Ha = np.zeros_like(dense.a)
        Sa = np.zeros_like(dense.a)
        for (i, j), m in h.items():
            Ha[i - dense.i0, j - dense.j0] += m
        for (i, j), m in s.items():
            Sa[i - dense.i0, j - dense.j0] += m
        calm = convolve(Ha + convolve(Sa, C), K)
        start = convolve(convolve(Ha, K), C) + convolve(Sa, K)
        out[pair] = (dense.cells(calm), dense.cells(start), len([1 for _ in h]) > 0, s.total())
    return out


def kde_maps(pairs_wanted, ltracks, step, sigma):
    """Training lines per cell, smoothed by a Gaussian of sigma yards (0: the cells themselves)."""
    from scipy.ndimage import gaussian_filter
    counts = defaultdict(Counter)
    for g, tr in ltracks.items():
        npc = int(g.split("-")[5])
        for p in tr:
            if (npc, p[1]) in pairs_wanted:
                counts[npc, p[1]][pt.cell(p[2], p[3], step)] += 1
    if not sigma:
        return counts
    out = {}
    for pair, cs in counts.items():
        pad = int(math.ceil(4*sigma/step)) + 1
        d = Dense(cs, pad)
        out[pair] = d.cells(gaussian_filter(d.a, sigma/step, mode="constant"))
    return out


def inclusion(scores, budget):
    """Cell -> inclusion weight for the best `budget` cells by score; a tie at the margin is
    shared evenly (the expected recall of a random order within the tie)."""
    groups = defaultdict(list)
    for c, s in scores.items():
        if s > 0:
            groups[s].append(c)
    out, used = {}, 0
    for s in sorted(groups, reverse=True):
        g = groups[s]
        if used >= budget:
            break
        w = min(1.0, (budget - used)/len(g))
        for c in g:
            out[c] = w
        used += len(g)*w
    return out


def places_scores(d, step):
    """Today's Places drawing ranked by its own tiers: pins and still regions, then the sure
    moving tier, then the rest of what the Book draws."""
    scores = {}
    for c in d.weak:
        scores[c] = 1
    for c in d.sure:
        scores[c] = 2
    for c in d.still:
        scores[c] = 3
    for s in d.spots:
        for c in pt.disc_cells(*s, step):
            scores[c] = 3
    return scores


def score_cut(args, first_day, out_rows, summary, folder, lives, tracks, deaths, pairs, rungs, path):
    from datetime import datetime, time, timedelta, timezone
    import numpy as np
    zone = timezone(timedelta(hours=ZONE_HOURS))
    cut = datetime.combine(first_day, time(), zone).timestamp()
    lua, c, exposure, zones = pt.replay(args.data, args.through_chunk, before=cut)
    step = c.Grid.SHAPE
    test = load_truth(args.truth, cut, step)
    wanted = set(test)
    print(first_day, len(wanted), "held-out pairs", flush=True)
    lv = cut_lives(lives, cut)
    tr, dth = cut_tracks(tracks, deaths, cut)
    pr = [r for r in paired_readings(lv, tr, dth, pairs, rungs) if r["gap"] <= 10]
    stations, sr = station_readings(lv, tr, rungs)
    sensors = Sensors(pr + sr)
    pins = [p for p in pin_lives(lv, tr, dth, pairs, sensors, rungs) if p["p"] is not None]
    for p in pins:
        n = p["p"].shape[0]
        ax = np.arange(n) * 0.5
        X, Y = np.meshgrid(p["X0"] + ax, p["Y0"] + ax, indexing="ij")
        p["cells"] = cell_mass(X, Y, p["p"], step)
        p["p"] = None
    vis = visit_posteriors(lv, sensors, rungs, cut=cut, step=step, want=wanted)
    by_life = defaultdict(list)
    for r in vis:
        by_life[r["life"]].append(r)
    disp = []
    for rs in by_life.values():
        good = [r for r in rs if r["r90"] <= 5]
        npairs = len(good)*(len(good)-1)//2
        for i, a in enumerate(good):
            for b in good[i+1:]:
                disp.append((math.dist((a["map_east"], a["map_south"]), (b["map_east"], b["map_south"])), 1/npairs))
    K = radial_kernel([d for d, _ in disp], step, [w for _, w in disp]) if disp else np.ones((1, 1))
    C = radial_kernel([p["pin_to_first_log"] for p in pins], step)
    paired_log = set(pairs.values())
    fused = fused_maps(wanted, vis, pins, tr, paired_log, K, C, step)
    # smoothed log density: the bandwidth with the best equal-size recall on the last training day
    last = max(day_of(p[0]) for v in tr.values() for p in v)
    val_cut = datetime.combine(datetime.fromisoformat(last).date(), time(), zone).timestamp()
    vtr, _ = cut_tracks(tr, dth, val_cut)
    val = defaultdict(Counter)
    for g, v in tr.items():
        for p in v:
            if p[0] >= val_cut:
                val[int(g.split("-")[5]), p[1]][pt.cell(p[2], p[3], step)] += 1
    choice = {}
    for sigma in (2, 4, 8, 16, 32, 64):
        kd = kde_maps(set(val), vtr, step, sigma)
        rec = []
        for k in SIZES:
            hits = lines = 0
            for pair, cs in val.items():
                w = inclusion(kd.get(pair, {}), k*len(cs))
                hits += sum(n*w.get(cc, 0) for cc, n in cs.items())
                lines += cs.total()
            rec.append(hits/lines if lines else 0)
        choice[sigma] = sum(rec)/len(rec)
    sigma = max(choice, key=lambda s: (choice[s], -s))
    logged = kde_maps(wanted, tr, step, 0)
    smooth = kde_maps(wanted, tr, step, sigma)
    summary[str(first_day)] = dict(
        sensors=sensors.summary(), pins=len(pins), visits=len(vis), harvest_lives=len(by_life),
        K_pairs=len(disp), K_quantiles=[round(x, 2) for x in weighted_quantiles(disp, (.5, .75, .9, .95, .99))] if disp else None,
        C_quantiles=q(p["pin_to_first_log"] for p in pins), validation_day=last,
        kde_choice={str(k): round(v, 4) for k, v in choice.items()}, kde_sigma=sigma,
        last_harvest_before_cut_s=cut - exposure.end, held_out_pairs=len(wanted))
    print(first_day, summary[str(first_day)], flush=True)
    for (npc, ui), by_day in sorted(test.items()):
        d = pt.display(lua, c, npc, ui)
        f = fused.get((npc, ui))
        methods = {
            "Places": {s: places_scores(d, step) for s in SAMPLES},
            "logged cells": {s: dict(logged.get((npc, ui), {})) for s in SAMPLES},
            "smoothed log": {s: smooth.get((npc, ui), {}) for s in SAMPLES},
            "fused": {"calm": f[0], "start": f[1], "all": dict(Counter(f[0]) + Counter(f[1]))} if f else {s: {} for s in SAMPLES},
        }
        harvest_lives = len({r["life"] for r in vis if (r["npc"], r["ui"]) == (npc, ui)})
        for sample in SAMPLES:
            occupied = Counter()
            for day in by_day.values():
                occupied.update(day[sample])
            if not occupied:
                continue
            need = len(occupied)
            for name, scores in methods.items():
                sc = scores[sample]
                drawn = sum(1 for v in sc.values() if v > 0)
                for k in (*SIZES, "drawn"):
                    budget = drawn if k == "drawn" else k*need
                    w = inclusion(sc, budget)
                    for day, counts in sorted(by_day.items()):
                        cs = counts[sample]
                        if not cs:
                            continue
                        out_rows.writerow((first_day, npc, ui, int(ui in zones), harvest_lives, name, sample, k, day,
                                           cs.total(), round(sum(n*w.get(cc, 0) for cc, n in cs.items()), 4),
                                           need, drawn))
    return summary


def score(args):
    folder = args.dir
    lives = load_edges(folder)
    tracks, deaths = load_tracks(folder)
    pairs = load_pairs(args.lives)
    rungs = load_rungs(folder)
    path = load_path(folder)
    summary = {}
    with (folder/"fusion-scores.csv").open("w", newline="") as f:
        w = csv.writer(f)
        w.writerow(("cut", "npc", "map", "open_world", "harvest_lives", "method", "sample", "size", "day",
                    "lines", "hits", "needed_cells", "drawn_cells"))
        for cut in sorted(set(args.cut)):
            score_cut(args, cut, w, summary, folder, lives, tracks, deaths, pairs, rungs, path)
            f.flush()
    with (folder/"fusion-cuts.json").open("w") as f:
        json.dump(summary, f, indent=1, default=str)


def summarize(args):
    """Pooled recall per cut, sample, method and size, with a whole-day bootstrap (2000
    resamples of the held-out days), leave-one-day-out ranges, one vote per pair, and
    the pairs each method can draw at all; also by group and for the largest pairs."""
    import random
    rows = defaultdict(lambda: defaultdict(lambda: [0, 0.0]))   # key -> day -> [lines, hits]
    pair_rows = defaultdict(lambda: [0, 0.0])
    drawn = defaultdict(set)
    pairs_all = defaultdict(set)
    meta = {}
    with (args.dir/"fusion-scores.csv").open(newline="") as f:
        for r in csv.DictReader(f):
            pair = (int(r["npc"]), int(r["map"]))
            meta[pair] = (r["open_world"] == "1", int(r["harvest_lives"]))
            groups = ["all pairs", "open world" if r["open_world"] == "1" else "instanced",
                      "Harvest saw the kind" if int(r["harvest_lives"]) else "Harvest never saw it"]
            if r["npc"] != "4949":
                groups.append("without Thrall")
            for g in groups:
                key = (r["cut"], r["sample"], r["method"], r["size"], g)
                cell = rows[key][r["day"]]
                cell[0] += int(r["lines"])
                cell[1] += float(r["hits"])
            pk = (r["cut"], r["sample"], r["method"], r["size"], pair)
            pair_rows[pk][0] += int(r["lines"])
            pair_rows[pk][1] += float(r["hits"])
            pairs_all[r["cut"], r["sample"]].add(pair)
            if int(r["drawn_cells"]):
                drawn[r["cut"], r["sample"], r["method"]].add(pair)
    rnd = random.Random(7)
    out = []
    for key, days in sorted(rows.items()):
        ds = sorted(days)
        tot = [sum(days[d][i] for d in ds) for i in (0, 1)]
        boots = []
        for _ in range(2000):
            pick = [ds[rnd.randrange(len(ds))] for _ in ds]
            n = sum(days[d][0] for d in pick)
            boots.append(sum(days[d][1] for d in pick)/n if n else 0)
        boots.sort()
        lodo = [(tot[1]-days[d][1])/(tot[0]-days[d][0]) for d in ds if tot[0] > days[d][0]]
        cut, sample, method, size, group = key
        votes = sorted(h/n for (c, s, m, z, p), (n, h) in pair_rows.items()
                       if (c, s, m, z) == key[:4] and n and (group == "all pairs" or _in_group(meta[p], p, group)))
        out.append(dict(cut=cut, sample=sample, method=method, size=size, group=group, lines=tot[0],
                        hits=round(tot[1], 1), recall=round(tot[1]/tot[0], 4) if tot[0] else None,
                        ci_lo=round(boots[49], 4), ci_hi=round(boots[1949], 4),
                        lodo_lo=round(min(lodo), 4) if lodo else None, lodo_hi=round(max(lodo), 4) if lodo else None,
                        days=len(ds), pairs=len(votes), vote_median=round(median(votes), 4) if votes else None,
                        vote_p90=round(quantiles(votes, (.9,))[0], 4) if votes else None,
                        drawn_pairs=len({p for p in drawn[cut, sample, method] if group == "all pairs" or _in_group(meta[p], p, group)})))
    write_csv(args.dir/"fusion-summary.csv", out)
    big = []
    for (cut, sample), ps in pairs_all.items():
        sizes = {p: pair_rows[(cut, sample, "Places", "1", p)][0] for p in ps}
        for p in sorted(ps, key=lambda p: -sizes[p])[:12]:
            row = dict(cut=cut, sample=sample, npc=p[0], map=p[1], lines=sizes[p], harvest_lives=meta[p][1])
            for m in ("Places", "logged cells", "smoothed log", "fused"):
                for z in ("1", "10", "drawn"):
                    n, h = pair_rows[(cut, sample, m, z, p)]
                    row[f"{m} {z}x" if z != "drawn" else f"{m} drawn"] = round(h/n, 3) if n else None
            big.append(row)
    write_csv(args.dir/"fusion-pairs-top.csv", big)
    print(len(out), "summary rows")


def _in_group(meta, pair, group):
    open_world, harvest = meta
    return {"open world": open_world, "instanced": not open_world, "Harvest saw the kind": harvest > 0,
            "Harvest never saw it": harvest == 0, "without Thrall": pair[0] != 4949}[group]


def main():
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = cli.add_subparsers(required=True)
    c = commands.add_parser("summarize")
    c.add_argument("--dir", type=Path, required=True)
    c.set_defaults(run=summarize)
    c = commands.add_parser("score")
    for a in ("dir", "lives", "truth", "data", "through-chunk"):
        c.add_argument("--" + a, type=Path, required=True)
    from datetime import date
    c.add_argument("--cut", type=date.fromisoformat, action="append", required=True)
    c.set_defaults(run=score)
    c = commands.add_parser("measure")
    c.add_argument("--dir", type=Path, required=True)
    c.add_argument("--lives", type=Path, required=True, help="the December sync's lives.csv")
    c.set_defaults(run=measure)
    c = commands.add_parser("tracks")
    for a in ("logs", "prefixes", "data", "out"):
        c.add_argument("--" + a, type=Path, required=True)
    c.set_defaults(run=tracks)
    c = commands.add_parser("journal")
    for a in ("data", "through-chunk", "out"):
        c.add_argument("--" + a, type=Path, required=True)
    c.set_defaults(run=journal)
    args = cli.parse_args()
    args.run(args)


if __name__ == "__main__":
    main()
