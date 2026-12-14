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
             today's Places, logged cells, smoothed log density and the fused method on later
             days, each at 1, 2, 5 and 10 times the fewest cells holding them, at its own drawn
             size and at Places' drawn size
    summarize --dir DIR
             recall with day-level uncertainty by cut, sample, method, size and group

Coordinates are yards east and south of a UI map's north-west corner (places_truth.frames).
Harvest's x, y are thousandths of that map: east = x * width / 1000, south = y * height / 1000.
The log clock is places_truth.CALIBRATION, the December sync's.
"""
import argparse
import csv
import json
import itertools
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
            if combatlog.world_actor(f, dst):
                yield "death", (dst, seg[0], t)
            continue
        if event in pt.ATTACK and src != dst and "0000000000000000" not in (src, dst):
            for guid in (src, dst):
                if combatlog.world_actor(f, guid):
                    hits[guid].add(t)
        ix = pt.BLOCK.get(event)
        if ix is None or len(f) < ix + 17:
            continue
        owner = f[ix]
        role = "both" if owner == src == dst else "src" if owner == src else "dst" if owner == dst else "other"
        if combatlog.world_actor(f, owner):
            points[owner].append((t, int(f[ix+16]), float(f[ix+14]), float(f[ix+15]), role, event))
        elif (owner == src and mine(src, f[3])) or (owner == dst and mine(dst, f[7])):
            frame = maps.get(int(f[ix+16]))
            if frame:
                yield "own", (seg[0], t, int(f[ix+16]), round(frame.west - float(f[ix+15]), 2),
                              round(frame.north - float(f[ix+14]), 2))
    yield from finish()


def tracks(args):
    maps = pt.frames(args.data)
    files = json.loads(args.prefixes.read_text())["files"]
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
        for name, entry in sorted(files.items()):
            size = entry["offset"]
            with (args.logs/name).open("rb") as src:
                if combatlog.prefix_hash(src, size).hexdigest() != entry["sha256"]:
                    raise ValueError(f"{name}: indexed prefix changed")
                src.seek(0)
                for kind, row in log_lines(pt.prefix(src, size), maps, seg):
                    writers[kind].writerow(row)
                    counts[kind] += 1
            print(name, dict(counts), flush=True)
    print(len(files), "files,", seg[0], "segments,", dict(counts))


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
SOFT_FIELDS = ("scope", "life", "guid", "npc", "ui", "epoch", "soft", "arc", "reach", "facing",
               "east", "south", "near", "combat", "target", "threat")


def chunk_files(last):
    if not last.is_file() or not last.stem.isdigit() or last.suffix != ".txt":
        raise ValueError("specify the last numbered .txt chunk in the snapshot")
    chunks = sorted((p for p in last.parent.glob("*.txt") if p.stem.isdigit() and int(p.stem) <= int(last.stem)),
                    key=lambda p: int(p.stem))
    for i, p in enumerate(chunks):
        if int(p.stem) != (0 if chunks[0].stem == "0" else 1) + i:
            raise ValueError("archive has a missing chunk")
    return chunks


def flag(v):
    return "" if v is None else int(v)


def plate_reach(record):
    """Grid.Trusted uses the session header for edges and the frozen settings for samples."""
    reach = num(record.get("nameplateMaxDistance"))
    if record.get("sample") is not None:
        if record.get("eligible") is not True or record.get("loading") is not False or reach != 45:
            return None
    elif (record.get("schema") or 0) < 13 or reach is None or reach < 45:
        return None
    if all(str(record.get(k)) == "1" for k in ("nameplateShowAll", "nameplateShowEnemies",
           "nameplateShowFriendlyNpcs", "nameplateShowEnemyMinus", "nameplateShowOffscreen")):
        return reach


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
                if r.get("start") != "chunk" or not scope:
                    scope = int(p.stem)
                    rungs_id = 0
                reach = plate_reach(r)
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
                rungs_id = len(rungs) + 1
                rungs[rungs_id] = {row["spell"]: (row["min"], row["max"]) for row in r["rows"] or []}
            elif kind == "edge" and reach is None:
                continue
            elif kind in ("edge", "at", "kill", "soft"):
                r["guid"] = lives.get((scope, r.get("life")), "")
                recs.append((scope, at, reach, rungs_id, r))
    clock.finish()
    args.out.mkdir(parents=True, exist_ok=True)
    with (args.out/"rungs.json").open("w") as f:
        json.dump(rungs, f)
    counts = Counter()
    with (args.out/"edges.csv").open("w", newline="") as ef, (args.out/"path.csv").open("w", newline="") as pf, \
            (args.out/"kills.csv").open("w", newline="") as kf, (args.out/"soft.csv").open("w", newline="") as sf:
        ew, pw, kw, sw = csv.writer(ef), csv.writer(pf), csv.writer(kf), csv.writer(sf)
        ew.writerow(EDGE_FIELDS)
        pw.writerow(("scope", "epoch", "exact", "ui", "east", "south", "as"))
        kw.writerow(("scope", "epoch", "npc", "ui", "east", "south", "late", "group"))
        sw.writerow(SOFT_FIELDS)
        for scope, at, reach, rid, r in recs:
            frame = maps.get(r.get("map"))
            east = south = None
            if frame and r.get("x") is not None and r.get("y") is not None:
                east, south = round(r["x"]*frame.width/1000, 3), round(r["y"]*frame.height/1000, 3)
            epoch = round(clock(scope, at, r.get("ms")), 3)
            kind = r["kind"]
            counts[kind] += 1
            if kind == "at":
                pw.writerow((scope, epoch, int(r.get("ms") is not None), r.get("map"), east, south, r.get("as")))
                continue
            if kind == "kill":
                kw.writerow((scope, epoch, r.get("npc"), r.get("map"), east, south, flag(r.get("late")), r.get("group")))
                continue
            if kind == "soft":
                if r.get("src") == "npc" and r.get("facing") is not None and east is not None:
                    sw.writerow((scope, r.get("life"), r["guid"], r.get("id"),
                                 r.get("map"), epoch, r.get("soft"), r.get("arc"), r.get("reach"), r.get("facing"),
                                 east, south, r.get("near"), flag(r.get("combat")), flag(r.get("target")), r.get("threat")))
                continue
            rng = r.get("range")
            rng = "" if rng is None else "|".join(f"{k}:{v}" for k, v in sorted(rng.items())) or "."
            ew.writerow((scope, r.get("life"), r["guid"], r.get("npc"), r.get("map"),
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
                 "tap", "combat", "threat", "speed", "runspeed", "mine", "reach", "rungs", "prev", "flips", "blur",
                 "pos_sigma")

    def calm(self):
        """Undisturbed as Harvest says it (Core.lua's H.Disturbed): out of combat, off the
        player's threat list, not tapped by another, alive, not loading, with a place."""
        return (self.combat == 0 and self.threat == -1 and self.tap == 0 and self.dead == 0
                and self.loading == 0 and self.xy is not None and self.reach is not None and self.reach >= 45)


class Soft:
    __slots__ = ("scope", "life", "guid", "npc", "ui", "t", "soft", "arc", "reach", "facing", "xy", "near",
                 "combat", "target", "threat", "blur")

    def calm(self):
        return (self.combat == 0 and self.threat == -1 and self.xy is not None and self.facing is not None)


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
            e.pos_sigma = 0.0
            key = e.guid or (e.scope, e.life)
            lives[key].append(e)
    for es in lives.values():
        es.sort(key=lambda e: e.t)
        prev = None
        for e in es:
            e.prev = prev if prev is not None and e.edge != "in" and prev.scope == e.scope and prev.ui == e.ui else None
            prev = None if e.edge == "out" or e.loading == 1 else e
    return lives


def load_soft(folder):
    """Optional calm/all NPC soft-target observations by Harvest life key, time order ({} when absent)."""
    path = folder / "soft.csv"
    if not path.is_file():
        return {}
    by = defaultdict(list)
    with path.open(newline="") as src:
        for r in csv.DictReader(src):
            if not r["east"] or not r["facing"]:
                continue
            s = Soft()
            s.scope, s.life, s.guid = int(r["scope"]), num(r["life"], int), r["guid"]
            s.npc, s.ui, s.t = int(r["npc"]), num(r["ui"], int), float(r["epoch"])
            s.soft, s.arc, s.reach = r["soft"], num(r["arc"], int), num(r["reach"])
            s.facing = float(r["facing"])
            s.xy = (float(r["east"]), float(r["south"]))
            s.near = num(r["near"], int)
            s.combat, s.target, s.threat = num(r["combat"], int), num(r["target"], int), num(r["threat"], int)
            s.blur = 0.0
            key = s.guid or ((s.scope, s.life) if s.life is not None else None)
            if key is not None:
                by[key].append(s)
    for vs in by.values():
        vs.sort(key=lambda s: s.t)
    return by


def load_kills(folder):
    """Ordinary Harvest kills (late != 1): (scope, epoch, npc, ui, east, south)."""
    path = folder / "kills.csv"
    if not path.is_file():
        return []
    out = []
    with path.open(newline="") as src:
        for r in csv.DictReader(src):
            if r["late"] == "1" or not r["npc"] or not r["ui"]:
                continue
            out.append((int(r["scope"]), float(r["epoch"]), int(r["npc"]), int(r["ui"]),
                        num(r["east"]), num(r["south"])))
    return out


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


def bearing_off(facing, px, py, cx, cy):
    """Signed degrees from player facing (radians, 0 north, CCW) to creature at (cx, cy) in yards
    (x east, y south), matching tools/soft_cone.py, and distance in yards."""
    dx, dy = cx - px, cy - py
    toward = math.atan2(-dx, -dy)
    off = (toward - facing + math.pi) % (2 * math.pi) - math.pi
    return math.degrees(off), math.hypot(dx, dy)


def paired_soft_readings(soft_by_life, tracks, deaths, pairs, stations):
    """Calm NPC soft-target bearing samples against paired log tracks (bracketed <= 10s) and
    stationary kinds (distance >= 2 yd so map-thousandth rounding does not dominate the angle)."""
    if not soft_by_life:
        return []
    out = []
    for key, ss in soft_by_life.items():
        lg = pairs.get(key) if isinstance(key, str) else None
        tr = tracks.get(lg) if lg else None
        ds = deaths.get(lg, ()) if lg else ()
        for s in ss:
            if not s.calm() or s.arc == 2:
                continue
            target = None
            if tr:
                br = bracket(tr, s.t, s.ui, ds)
                if br and br[1][0] - br[0][0] <= 10.0:
                    target = interpolate(br[0], br[1], s.t)
            if target is None:
                target = stations.get((s.npc, s.ui))
            if target is not None:
                off, dist = bearing_off(s.facing, s.xy[0], s.xy[1], target[0], target[1])
                if dist >= 2.0:
                    out.append((s.soft, s.arc, off, dist))
    return out


def plate_pairs(lives, tracks, maps, margin=6.0):
    """Mutually unique Harvest-to-log life pairs from open plate visits: same NPC and world map,
    with a log position on the visit's UI map within plate reach of the interpolated player."""
    log_by_npc = defaultdict(list)
    for g, tr in tracks.items():
        parts = g.split("-")
        if len(parts) < 6 or not parts[5].isdigit() or not tr:
            continue
        log_by_npc[int(parts[5]), int(parts[3])].append((tr[0][0], tr[-1][0], g, tr))
    cand_h = defaultdict(set)
    cand_l = defaultdict(set)
    for key, es in lives.items():
        if not isinstance(key, str) or not es:
            continue
        npc = es[0].npc
        visits, cur = [], []
        for e in es:
            if e.prev is None:
                if cur:
                    visits.append(cur)
                cur = [e]
            else:
                cur.append(e)
        if cur:
            visits.append(cur)
        for vis in visits:
            ui = vis[0].ui
            frame = maps.get(ui) if maps else None
            wmap = frame.instance if frame else None
            pts = [(e.t, e.xy[0], e.xy[1]) for e in vis if e.xy is not None]
            if not pts or wmap is None:
                continue
            t0, t1 = vis[0].t, vis[-1].t
            reach = max((float(e.reach) if e.reach is not None else 45.0) for e in vis) + margin
            for lt0, lt1, lg, tr in log_by_npc.get((npc, wmap), ()):
                if lt1 < t0 - 1.0 or lt0 > t1 + 1.0:
                    continue
                i = bisect_left(tr, (t0 - 1.0,))
                while i < len(tr) and tr[i][0] <= t1 + 1.0:
                    p = tr[i]
                    if p[1] == ui:
                        j = bisect_left(pts, (p[0],))
                        if j == 0:
                            px, py = pts[0][1], pts[0][2]
                        elif j >= len(pts):
                            px, py = pts[-1][1], pts[-1][2]
                        else:
                            pa, pb = pts[j - 1], pts[j]
                            w = (p[0] - pa[0]) / (pb[0] - pa[0]) if pb[0] > pa[0] else 0.0
                            px, py = pa[1] + (pb[1] - pa[1]) * w, pa[2] + (pb[2] - pa[2]) * w
                        if math.dist((px, py), (p[2], p[3])) <= reach:
                            cand_h[key].add(lg)
                            cand_l[lg].add(key)
                            break
                    i += 1
    return {h: next(iter(ls)) for h, ls in cand_h.items()
            if len(ls) == 1 and len(cand_l[next(iter(ls))]) == 1}


def calibrate_death_tol(kills, deaths, tracks, maps=None):
    """Calibrate kill-to-UNIT_DIED clock tolerance from unambiguous same-NPC, same-map residuals."""
    guid_uis = {g: {p[1] for p in tr} for g, tr in tracks.items()}
    by_npc = defaultdict(list)
    for g, ds in deaths.items():
        parts = g.split("-")
        if len(parts) < 6 or not parts[5].isdigit():
            continue
        npc, wmap = int(parts[5]), int(parts[3])
        uis = guid_uis.get(g, set())
        for dt in ds:
            by_npc[npc].append((dt, g, wmap, uis))
    abs_dts = []
    for _, kt, npc, ui, _, _ in kills:
        frame = maps.get(ui) if maps else None
        wmap = frame.instance if frame else None
        cands = [abs(dt - kt) for dt, _, lwmap, luis in by_npc.get(npc, ())
                 if abs(dt - kt) <= 5.0 and (ui in luis or (wmap is not None and lwmap == wmap))]
        if len(cands) == 1:
            abs_dts.append(cands[0])
    if len(abs_dts) >= 10:
        mu, s, _, _ = robust(abs_dts)
        return min(5.0, max(mu + 4 * s, 1.5))
    return 2.0


def death_pairs(kills, deaths, tracks, lives, maps=None, existing=None, tol=None):
    """Recover additional mutually unique Harvest-to-log life pairs by matching ordinary Harvest
    PARTY_KILL records with combat-log UNIT_DIED/UNIT_DESTROYED events (same NPC, same UI/world map,
    uniquely matched within calibrated clock tolerance) and linking to the unique Harvest life active
    on that scope/NPC/UI at death time."""
    merged = dict(existing or {})
    if not kills or not deaths:
        return merged
    if tol is None:
        tol = calibrate_death_tol(kills, deaths, tracks, maps)
    used_l = set(merged.values())
    guid_uis = {g: {p[1] for p in tr} for g, tr in tracks.items()}
    death_by_npc = defaultdict(list)
    for g, ds in deaths.items():
        parts = g.split("-")
        if len(parts) < 6 or not parts[5].isdigit():
            continue
        npc, wmap = int(parts[5]), int(parts[3])
        uis = guid_uis.get(g, set())
        for dt in ds:
            death_by_npc[npc].append((dt, g, wmap, uis))
    for v in death_by_npc.values():
        v.sort()

    # Step 1: mutually unique kill <-> log death matches within tol
    kill_cands = defaultdict(set)
    death_cands = defaultdict(set)
    for idx, (scope, kt, npc, ui, _, _) in enumerate(kills):
        frame = maps.get(ui) if maps else None
        wmap = frame.instance if frame else None
        for dt, lg, lwmap, luis in death_by_npc.get(npc, ()):
            if abs(dt - kt) <= tol and (ui in luis or (wmap is not None and lwmap == wmap)):
                kill_cands[idx].add(lg)
                death_cands[lg].add(idx)

    life_by_scope_npc = defaultdict(lambda: defaultdict(list))
    for key, es in lives.items():
        if isinstance(key, str):
            for event in es:
                life_by_scope_npc[event.scope, event.npc][key].append(event)

    # Step 2: link unique kill->log_guid to unique Harvest life active near death time
    cand_h = defaultdict(set)
    cand_l = defaultdict(set)
    for idx, lgs in kill_cands.items():
        if len(lgs) != 1:
            continue
        lg = next(iter(lgs))
        if len(death_cands[lg]) != 1:
            continue
        scope, kt, npc, ui, _, _ = kills[idx]
        dead_hits, active_hits = [], []
        for hg, es in life_by_scope_npc[scope, npc].items():
            es_ui = [e for e in es if e.ui == ui]
            if not es_ui:
                continue
            if any(e.dead == 1 and abs(e.t - kt) <= tol + 1.0 for e in es_ui):
                dead_hits.append(hg)
            if any(-15.0 <= e.t - kt <= tol + 1.0 for e in es_ui):
                active_hits.append(hg)
        picks = dead_hits if len(dead_hits) == 1 else active_hits
        if len(picks) == 1:
            hg = picks[0]
            cand_h[hg].add(lg)
            cand_l[lg].add(hg)

    for hg, lgs in cand_h.items():
        if len(lgs) != 1:
            continue
        lg = next(iter(lgs))
        if len(cand_l[lg]) != 1:
            continue
        if hg not in merged and lg not in used_l:
            merged[hg] = lg
            used_l.add(lg)
    return merged


class Sensors:
    """Calibrated distance sensors (and optional soft-target directional cone), every number
    measured on paired or station readings."""

    def __init__(self, readings, soft_readings=None):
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
        self.fit_soft(soft_readings or ())

    def fit_soft(self, soft_readings):
        """Calibrate optional soft-target bearing spread (sigma_deg, eps, n) per (kind, arc) and
        pooled per arc from paired/station samples. Arc 2 ('anywhere in targeting area') is skipped."""
        self.soft = {}
        self.soft_arc = {}
        by_ka = defaultdict(list)
        by_a = defaultdict(list)
        for kind, arc, off, _ in soft_readings:
            if arc == 2 or arc is None:
                continue
            by_ka[kind, arc].append(off)
            by_a[arc].append(off)
        for (kind, arc), vals in by_ka.items():
            if len(vals) >= 5:
                _, s, eps, n = robust(vals)
                self.soft[kind, arc] = (s, eps, n)
        for arc, vals in by_a.items():
            if len(vals) >= 5:
                _, s, eps, n = robust(vals)
                self.soft_arc[arc] = (s, eps, n)

    def soft_cone(self, kind, arc):
        """Calibrated (sigma_deg, eps, n) for a soft-target kind and arc, or None when unavailable."""
        if arc == 2 or arc is None:
            return None
        return self.soft.get((kind, arc)) or self.soft_arc.get(arc)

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
        self.show = v[math.ceil(.99*len(v))-1]

    def ring(self, ring, npc):
        mu, s, eps, _ = self.pooled[ring]
        k = self.kinds[ring].get(npc)
        return (k[0] if k else mu), s, eps

    def summary(self):
        out = {k: v for k, v in self.pooled.items()}
        out["show_p99"] = self.show
        out["state_eps"] = {f"{r}{'in' if i else 'out'}": v for (r, i), v in self.state_eps.items()}
        out["tau2"] = self.tau2
        if self.soft or self.soft_arc:
            out["soft"] = {f"{k}_arc{a}": v for (k, a), v in sorted(self.soft.items())}
            out["soft_arc"] = {f"arc{a}": v for a, v in sorted(self.soft_arc.items())}
        return out


# ---------------------------------------------------------------- likelihood on a grid

SQ2PI = math.sqrt(2*math.pi)


def _phi(z):
    from scipy.special import ndtr
    return ndtr(z)


def reading_loglik(e, X, Y, sensors, rungs, flips_now, grid):
    """log P(this edge's state | creature at each grid point): rings A and B (a flip is a
    density at the radius, a steady state a bound), spell rungs, and the plate shown.
    Each factor mixes in its measured outlier weight; the grid's own step (and any player
    position uncertainty pos_sigma for whole-second mid-walk path points) adds its variance."""
    import numpy as np
    d = np.hypot(X - e.xy[0], Y - e.xy[1])
    ll = np.zeros_like(d)
    ps = getattr(e, "pos_sigma", 0.0) or 0.0
    q2 = grid*grid/6.0 + ps*ps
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


def soft_loglik(s, X, Y, sensors, grid):
    """log P(soft-target bearing | creature at each grid point), using the calibrated angular
    spread for (s.soft, s.arc). Returns zeros when no soft calibration is available (or arc == 2)."""
    import numpy as np
    cone_fn = getattr(sensors, "soft_cone", None)
    cal = cone_fn(s.soft, s.arc) if cone_fn else None
    if cal is None:
        return np.zeros_like(X)
    sigma, eps = cal[0], cal[1]
    dx = X - s.xy[0]
    dy = Y - s.xy[1]
    d = np.hypot(dx, dy)
    toward = np.arctan2(-dx, -dy)
    off = np.degrees((toward - s.facing + math.pi) % (2 * math.pi) - math.pi)
    geom = np.degrees(np.arctan2(grid, np.maximum(d, grid)))
    s_eff = np.sqrt(sigma * sigma + geom * geom)
    return np.log((1 - eps) * np.exp(-0.5 * (off / s_eff) ** 2) / (s_eff * SQ2PI) + eps / 360.0)


_DISC_CACHE = {}


def _blur_disc(rho, grid):
    import numpy as np
    key = (int(rho / grid), round(rho / grid, 2))
    d = _DISC_CACHE.get(key)
    if d is None:
        k = key[0]
        kx = np.arange(-k, k + 1)
        disc = (np.hypot(*np.meshgrid(kx, kx, indexing="ij")) <= rho / grid).astype(float)
        d = disc / disc.sum()
        _DISC_CACHE[key] = d
    return d


def posterior(readings, center, half, grid, sensors, rungs, extra=None, soft=None, tight=False):
    """Normalized posterior over creature XY on a square window, uniform prior. A reading
    with .blur > 0 (yards the creature could have walked between it and the reference time)
    has its likelihood spread over a disc of that radius. Optional `soft` observations narrow
    the posterior directionally when calibrated, and are ignored when absent."""
    import numpy as np
    # a reading whose walking allowance exceeds the plate's own reach says less than the
    # window already assumes: left out, so the window stays bounded
    readings = [e for e in readings if (getattr(e, "blur", 0) or 0) <= sensors.show] or readings[-1:]
    if (getattr(readings[0], "blur", 0) or 0) > sensors.show:
        readings[0].blur = sensors.show
    soft_use = [s for s in (soft or ()) if (getattr(s, "blur", 0) or 0) <= sensors.show]
    if not tight:
        half += max([getattr(e, "blur", 0) or 0 for e in readings] + [getattr(s, "blur", 0) or 0 for s in soft_use])
    n = int(math.ceil(half/grid))
    ax = np.arange(-n, n+1) * grid
    X, Y = np.meshgrid(center[0] + ax, center[1] + ax, indexing="ij")
    ll = np.zeros_like(X)

    def blur_add(li, rho):
        nonlocal ll
        if rho >= grid:
            m = li.max()
            li = np.log(convolve(np.exp(li - m), _blur_disc(rho, grid)) + 1e-300) + m
        ll += li

    for e in readings:
        li = reading_loglik(e, X, Y, sensors, rungs, e.flips, grid)
        blur_add(li, getattr(e, "blur", 0) or 0)
    for s in soft_use:
        li = soft_loglik(s, X, Y, sensors, grid)
        if np.any(li != 0):
            blur_add(li, getattr(s, "blur", 0) or 0)
    if extra is not None:
        ll += extra(X, Y)
    ll -= ll.max()
    p = np.exp(ll)
    return X, Y, p / p.sum()


def calm_speed(lives):
    """A calm creature's expected speed, yd/s: the mean GetUnitSpeed over every calm edge."""
    v = [e.speed for es in lives.values() for e in es if e.calm() and e.speed is not None]
    return sum(v) / len(v)


def set_blur(visit, t_ref, expected):
    """Each reading's walking allowance to t_ref: the fastest speed Harvest read on the
    creature between them, and never less than a calm creature's expected speed, times the
    time apart. Speeds read only at edges miss a walk begun and ended between two of them."""
    for e in visit:
        lo, hi = sorted((e.t, t_ref))
        known = [x.speed for x in visit if lo <= x.t <= hi and x.speed is not None]
        e.blur = max(known + [expected]) * (hi - lo)


def map_point(X, Y, p):
    import numpy as np
    i, j = np.unravel_index(np.argmax(p), p.shape)
    return float(X[i, j]), float(Y[i, j])


def runspeed_of(es, fallback):
    v = [e.runspeed for e in es if e.runspeed]
    return median(v) if v else fallback


def expand_visit_with_path(visit, walk_path, min_sep=4.0, path_sigma=0.0, max_per_gap=6):
    """Insert intermediate player path positions between consecutive calm edges (a, b) of an
    open plate visit whenever neither `near` nor `range` changed between them (and neither was
    in combat or loading). Points are spaced by at least `min_sep` yards (and capped per gap)
    to avoid over-counting correlated stationary samples; whole-second `at` path points carry `path_sigma`."""
    if not walk_path or len(visit) < 2:
        return list(visit)
    out = [visit[0]]
    for a, b in zip(visit, visit[1:]):
        if (a.calm() and b.calm() and a.edge != "out" and a.ui == b.ui and a.scope == b.scope
                and a.near == b.near and a.range == b.range and b.t > a.t):
            seq = walk_path.get(a.scope)
            if seq:
                i = bisect_left(seq, (a.t + 1e-6,))
                last_xy = a.xy
                added = []
                while i < len(seq) and seq[i][0] < b.t - 1e-6:
                    pt_t, pt_ui, east, south, exact = seq[i]
                    i += 1
                    if pt_ui != a.ui:
                        continue
                    xy = (east, south)
                    if math.dist(xy, last_xy) < min_sep or math.dist(xy, b.xy) < min_sep:
                        continue
                    added.append((pt_t, xy, exact))
                    last_xy = xy
                if len(added) > max_per_gap:
                    step_k = len(added) / max_per_gap
                    added = [added[int(k * step_k)] for k in range(max_per_gap)]
                for pt_t, xy, exact in added:
                    h = Edge()
                    h.scope, h.life, h.guid, h.npc, h.ui = a.scope, a.life, a.guid, a.npc, a.ui
                    h.t, h.edge, h.near, h.range, h.rungs = pt_t, "hold", a.near, a.range, a.rungs
                    h.dead = h.loading = h.tap = h.combat = 0
                    h.threat, h.mine, h.reach, h.runspeed = -1, a.mine, a.reach, a.runspeed
                    h.speed = None
                    h.xy = xy
                    h.prev = out[-1]
                    h.flips = []
                    h.blur = 0.0
                    h.pos_sigma = 0.0 if exact else path_sigma
                    out.append(h)
        out.append(b)
    return out


def visit_soft(visit, soft_by_life, life_key, t_ref, expected, min_sep=4.0):
    """Calm soft-target bearing observations for `life_key` on `visit[0].ui` during the visit
    window, deduplicated by player movement/turn and given walking blur relative to `t_ref`."""
    if not soft_by_life:
        return []
    ss = soft_by_life.get(life_key)
    if not ss:
        return []
    t0, t1, ui = visit[0].t - 1.0, visit[-1].t + 1.0, visit[0].ui
    kept = []
    for s in ss:
        if s.t < t0 or s.t > t1 or s.ui != ui or not s.calm() or s.arc == 2:
            continue
        if kept:
            prev = kept[-1]
            ang = abs(((s.facing - prev.facing + math.pi) % (2 * math.pi)) - math.pi)
            if math.dist(s.xy, prev.xy) < min_sep and math.degrees(ang) < 10.0:
                continue
        lo, hi = sorted((s.t, t_ref))
        known = [x.speed for x in visit if lo <= x.t <= hi and x.speed is not None]
        s.blur = max(known + [expected]) * (hi - lo)
        kept.append(s)
    return kept


def pin_lives(lives, tracks, deaths, pairs, sensors, rungs, expected, grid=0.5,
              walk_path=None, path_sigma=0.0, soft_by_life=None, need_at_hit=True):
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
        expanded = expand_visit_with_path(visit, walk_path, max(grid, 4.0), path_sigma)
        dt = t0 - calm[-1].t
        run = runspeed_of(es, pooled_run)
        reach = run * dt
        last = calm[-1].xy
        base_bound = 75.8 if calm[-1].mine == 1 else sensors.show
        set_blur(expanded, calm[-1].t, expected)
        sh_calm = visit_soft(visit, soft_by_life, hg, calm[-1].t, expected)
        X, Y, alone = posterior(expanded, last, base_bound + 4 * grid, grid, sensors, rungs, soft=sh_calm, tight=True)
        if need_at_hit:
            set_blur(expanded, t0, expected)
            sh_hit = visit_soft(visit, soft_by_life, hg, t0, expected)
            hit_half = base_bound + min(calm[-1].blur, sensors.show) + 4 * grid
            Xh, Yh, at_hit = posterior(expanded, last, hit_half, grid, sensors, rungs, soft=sh_hit, tight=True)
        else:
            Xh, Yh, at_hit = X, Y, alone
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

def load_path(folder, all_points=False):
    """The player's positions by scope, time order. With all_points=False (default), only
    exact-ms positions (4-tuples for player_velocity/lag_fit); with all_points=True, every
    path point as (epoch, ui, east, south, exact_bool) for mid-walk open-plate exclusion."""
    by = defaultdict(list)
    with (folder/"path.csv").open(newline="") as src:
        for r in csv.DictReader(src):
            if not r["east"]:
                continue
            exact = r["exact"] == "1"
            if not all_points and not exact:
                continue
            row = (float(r["epoch"]), int(r["ui"]), float(r["east"]), float(r["south"]))
            by[int(r["scope"])].append(row + (exact,) if all_points else row)
    for v in by.values():
        v.sort()
    return by


def measure_path_sigma(walk_path):
    """Median horizontal error (yd) of whole-second `at` path points against bracketed
    exact-ms positions within 1 s on the same UI map (0.0 when no brackets exist)."""
    errs = []
    for pts in walk_path.values():
        ex = [p for p in pts if p[4]]
        if not ex:
            continue
        for t, ui, e, s, exact in pts:
            if exact:
                continue
            i = bisect_left(ex, (t,))
            a = next((p for p in reversed(ex[max(0, i-10):i]) if p[1] == ui and t - p[0] <= 1.0), None)
            b = next((p for p in ex[i:i+10] if p[1] == ui and p[0] - t <= 1.0), None)
            if a and b and b[0] > a[0]:
                w = (t - a[0]) / (b[0] - a[0])
                errs.append(math.dist((e, s), (a[2] + (b[2] - a[2]) * w, a[3] + (b[3] - a[3]) * w)))
    return median(errs) if errs else 0.0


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


def visit_posterior(visit, sensors, rungs, grid, soft=None):
    # Anchor the grid around the tightest open-plate bound whose walking blur is within plate reach,
    # because the creature at t_ref cannot lie outside that disc; avoids huge empty grids on long walks.
    usable = [e for e in visit if (getattr(e, "blur", 0) or 0) <= sensors.show] or visit[-1:]
    open_edges = [e for e in usable if e.edge != "out"]
    if open_edges:
        anchor = min(open_edges, key=lambda e: (75.8 if e.mine == 1 else sensors.show) + (getattr(e, "blur", 0) or 0))
        bound = (75.8 if anchor.mine == 1 else sensors.show) + min(getattr(anchor, "blur", 0) or 0, sensors.show)
        return posterior(visit, anchor.xy, bound + 4 * grid, grid, sensors, rungs, soft=soft, tight=True)
    xs, ys = [e.xy[0] for e in usable], [e.xy[1] for e in usable]
    center = ((min(xs)+max(xs))/2, (min(ys)+max(ys))/2)
    half = max(max(xs)-min(xs), max(ys)-min(ys))/2 + max([sensors.show] + [75.8 for e in usable if e.mine == 1]) + 2*grid
    return posterior(visit, center, half, grid, sensors, rungs, soft=soft)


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


def visit_posteriors(lives, sensors, rungs, expected, step, grid=1.0, cut=math.inf, want=None,
                     walk_path=None, path_sigma=0.0, soft_by_life=None):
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
            expanded = expand_visit_with_path(visit, walk_path, step, path_sigma)
            set_blur(expanded, ref, expected)
            sv = visit_soft(visit, soft_by_life, key, ref, expected, step)
            X, Y, p = visit_posterior(expanded, sensors, rungs, grid, soft=sv)
            pair = (visit[0].npc, visit[0].ui)
            a90 = hpd_area(p, grid, .9)
            mpx, mpy = map_point(X, Y, p)
            row = dict(life=key, npc=pair[0], ui=pair[1], t0=visit[0].t, t1=visit[-1].t, t_ref=ref, readings=len(expanded),
                       ring_flips=sum(f[0] in ("A", "B") for e in visit for f in e.flips),
                       rung_flips=sum(f[0] == "rung" for e in visit for f in e.flips),
                       soft_obs=len(sv),
                       moving=sum(1 for e in visit if e.speed), walk_yd=round(max(e.blur for e in expanded), 2),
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


def grid_step():
    """The side of the Compendium's map cell, yards (Grid.lua's SHAPE): the resolution maps are drawn at."""
    import sim_places
    G, _, _ = sim_places.load(sim_places.luagame.runtime())
    return G.SHAPE


def revisits(vis, step):
    """Same-life displacement between calm visits on one UI map, each pinned within one map
    cell (90% radius at most the cell's side, so a visit's own error is below the resolution a
    kernel is drawn at): (seconds apart, yards, weight), every life on every map one unit."""
    by_life = defaultdict(list)
    for r in vis:
        if r["r90"] <= step:
            by_life[r["life"], r["ui"]].append(r)
    out = []
    for rs in by_life.values():
        npairs = len(rs)*(len(rs)-1)//2
        for i, a in enumerate(rs):
            for b in rs[i+1:]:
                out.append((b["t_ref"] - a["t_ref"], math.dist((a["map_east"], a["map_south"]), (b["map_east"], b["map_south"])), 1/npairs))
    return out


def cut_soft(soft_by_life, cut):
    if not soft_by_life:
        return {}
    out = {}
    for k, ss in soft_by_life.items():
        ss = [s for s in ss if s.t < cut]
        if ss:
            out[k] = ss
    return out


def cut_path(walk_path, cut):
    if not walk_path:
        return {}
    return {sc: [p for p in pts if p[0] < cut] for sc, pts in walk_path.items()}


def measure(args):
    """The three intersections, every quantity with its count."""
    folder = args.dir
    lives = load_edges(folder)
    tracks, deaths = load_tracks(folder)
    base_pairs = load_pairs(args.lives)
    kills = load_kills(folder)
    pairs = death_pairs(kills, deaths, tracks, lives, existing=base_pairs)
    rungs = load_rungs(folder)
    path = load_path(folder)
    walk_path = load_path(folder, all_points=True)
    path_sigma = measure_path_sigma(walk_path)
    soft_by_life = load_soft(folder)
    report = {}
    paired = paired_readings(lives, tracks, deaths, pairs, rungs)
    stations, station_rows = station_readings(lives, tracks, rungs)
    usable = [r for r in paired if r["gap"] <= 10]
    soft_samples = paired_soft_readings(soft_by_life, tracks, deaths, pairs, stations)
    sensors = Sensors(usable + station_rows, soft_readings=soft_samples)
    report["calibration"] = dict(
        paired_edges_bracketed=len(paired), paired_edges_gap10=len(usable), paired_lives=len({r["hg"] for r in usable}),
        base_pairs=len(base_pairs), death_recovered_pairs=len(pairs) - len(base_pairs), path_sigma=round(path_sigma, 3),
        soft_samples=len(soft_samples),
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

    expected = calm_speed(lives)
    pins = pin_lives(lives, tracks, deaths, pairs, sensors, rungs, expected,
                     walk_path=walk_path, path_sigma=path_sigma, soft_by_life=soft_by_life)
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
    speeds = [e.speed for es in lives.values() for e in es if e.calm() and e.speed is not None]
    report["movement_harvest_speed"] = dict(n=len(speeds), moving=sum(s > 0 for s in speeds),
                                            moving_speed=q(s for s in speeds if s > 0), mean=expected)
    print("movement", flush=True)

    step = grid_step()
    vis = visit_posteriors(lives, sensors, rungs, expected, step, want=set(),
                           walk_path=walk_path, path_sigma=path_sigma, soft_by_life=soft_by_life)
    write_csv(folder/"visits.csv", ({k: v for k, v in r.items() if k != "cells"} for r in vis))
    disp = defaultdict(list)
    for lag, d, w in revisits(vis, step):
        disp[lag_bin(lag)].append((d, w))
    tight = [r for r in vis if r["r90"] <= step]
    vh = homes([dict(r, life=str(r["life"])) for r in tight])
    report["harvest_visits"] = dict(
        visits=len(vis), lives=len({r["life"] for r in vis}), r90=q(r["r90"] for r in vis), area90=q(r["area90"] for r in vis),
        with_ring_flip=sum(r["ring_flips"] > 0 for r in vis), within_a_cell=len(tight), cell=step,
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
            if t < cut or not r["east_yd"]:
                continue
            c = pt.cell(float(r["east_yd"]), float(r["south_yd"]), step)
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


def life_fields(pairs_wanted, vis, pins, ltracks, pairs, step):
    """Yield one home or start distribution per identity and map, with its observation count."""
    by_map = defaultdict(lambda: defaultdict(list))
    for r in vis:
        pair = r["npc"], r["ui"]
        if pair in pairs_wanted:
            by_map[pair][r["life"]].append(r["cells"])
    for p in pins:
        pair = p["npc"], p["ui"]
        if pair in pairs_wanted:
            by_map[pair][p["harvest_guid"]] = [p["cells"]]
    represented = set()
    log_maps = {guid: {p[1] for p in tr} for guid, tr in ltracks.items()}
    for pair, lives in by_map.items():
        for identity, visits in lives.items():
            guid = pairs.get(identity, identity)
            log = guid if pair[1] in log_maps.get(guid, ()) else None
            if (pair, guid) in represented:
                raise ValueError(f"multiple Harvest lives identified as {guid} on {pair}")
            represented.add((pair, guid))
            cells = Counter()
            for v in visits:
                add(cells, v, 1 / (len(visits) * sum(v.values())))
            yield pair, identity, log, "calm", len(visits), cells
    for guid, track in ltracks.items():
        npc = int(guid.split("-")[5])
        by_ui = defaultdict(list)
        for p in track:
            by_ui[p[1]].append(p)
        for ui, points in by_ui.items():
            pair = npc, ui
            if pair not in pairs_wanted or (pair, guid) in represented:
                continue
            calm = list(itertools.takewhile(lambda p: not p[4], points))
            cells = Counter(pt.cell(p[2], p[3], step) for p in calm or points[:1])
            yield pair, None, guid, "calm" if calm else "start", 1, cells


def fused_evidence(pairs_wanted, vis, pins, ltracks, pairs, step):
    home, starts = defaultdict(Counter), defaultdict(Counter)
    for pair, _, _, kind, _, cells in life_fields(pairs_wanted, vis, pins, ltracks, pairs, step):
        add((home if kind == "calm" else starts)[pair], cells, 1 / sum(cells.values()))
    return home, starts


def fused_map(h, s, K, C):
    """One pair's predicted calm and fight-start mass on cells from its homes h and starts s:
    calm = (homes + starts carried back by the measured pull C) * K, starts = homes * K * C +
    starts * K."""
    import numpy as np
    dense = Dense(h + s, max(K.shape[0], C.shape[0]))
    Ha = np.zeros_like(dense.a)
    Sa = np.zeros_like(dense.a)
    for (i, j), m in h.items():
        Ha[i - dense.i0, j - dense.j0] += m
    for (i, j), m in s.items():
        Sa[i - dense.i0, j - dense.j0] += m
    calm = convolve(Ha + convolve(Sa, C), K)
    start = convolve(convolve(Ha, K), C) + convolve(Sa, K)
    return dense.cells(calm), dense.cells(start)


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


def score_cut(args, first_day, out_rows, summary, lives, tracks, deaths, maps, rungs,
              kills=(), walk_path=None, soft_by_life=None):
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
    wp = cut_path(walk_path, cut)
    psig = measure_path_sigma(wp)
    sf = cut_soft(soft_by_life, cut)
    ks = [k for k in kills if k[1] < cut]
    cut_pairs = death_pairs(ks, dth, tr, lv, maps, plate_pairs(lv, tr, maps))
    pr = [r for r in paired_readings(lv, tr, dth, cut_pairs, rungs) if r["gap"] <= 10]
    stations, sr = station_readings(lv, tr, rungs)
    soft_samples = paired_soft_readings(sf, tr, dth, cut_pairs, stations)
    sensors = Sensors(pr + sr, soft_readings=soft_samples)
    expected = calm_speed(lv)
    pins = [p for p in pin_lives(lv, tr, dth, cut_pairs, sensors, rungs, expected,
                                 walk_path=wp, path_sigma=psig, soft_by_life=sf) if p["p"] is not None]
    for p in pins:
        n = p["p"].shape[0]
        ax = np.arange(n) * 0.5
        X, Y = np.meshgrid(p["X0"] + ax, p["Y0"] + ax, indexing="ij")
        p["cells"] = cell_mass(X, Y, p["p"], step)
        p["p"] = None
    vis = visit_posteriors(lv, sensors, rungs, expected, step, cut=cut,
                           walk_path=wp, path_sigma=psig, soft_by_life=sf)
    disp = [(d, w) for _, d, w in revisits(vis, step)]
    K = radial_kernel([d for d, _ in disp], step, [w for _, w in disp])
    C = radial_kernel([p["pin_to_first_log"] for p in pins], step)
    seen_homes, seen_starts = fused_evidence(wanted, vis, pins, tr, cut_pairs, step)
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
        sensors=sensors.summary(), calm_speed=expected, pins=len(pins), visits=len(vis),
        harvest_lives=len({r["life"] for r in vis}),
        K_pairs=len(disp), K_cells=K.shape[0], C_cells=C.shape[0], K_quantiles=[round(x, 2) for x in weighted_quantiles(disp, (.5, .75, .9, .95, .99))],
        C_quantiles=q(p["pin_to_first_log"] for p in pins), validation_day=last,
        kde_choice={str(k): round(v, 4) for k, v in choice.items()}, kde_sigma=sigma,
        last_harvest_before_cut_s=cut - exposure.end, held_out_pairs=len(wanted))
    print(first_day, summary[str(first_day)], flush=True)
    for (npc, ui), by_day in sorted(test.items()):
        d = pt.display(lua, c, npc, ui)
        h, s = seen_homes.get((npc, ui), Counter()), seen_starts.get((npc, ui), Counter())
        f = fused_map(h, s, K, C) if h or s else None
        methods = {
            "Places": {s: places_scores(d, step) for s in SAMPLES},
            "logged cells": {s: dict(logged.get((npc, ui), {})) for s in SAMPLES},
            "smoothed log": {s: smooth.get((npc, ui), {}) for s in SAMPLES},
            "fused": {"calm": f[0], "start": f[1], "all": dict(Counter(f[0]) + Counter(f[1]))} if f else dict.fromkeys(SAMPLES, {}),
        }
        harvest_lives = len({r["life"] for r in vis if (r["npc"], r["ui"]) == (npc, ui)})
        for sample in SAMPLES:
            occupied = Counter()
            for day in by_day.values():
                occupied.update(day[sample])
            if not occupied:
                continue
            need = len(occupied)
            places = sum(1 for v in methods["Places"][sample].values() if v > 0)
            for name, scores in methods.items():
                sc = scores[sample]
                drawn = sum(1 for v in sc.values() if v > 0)
                for k in (*SIZES, "drawn", "as Places"):
                    budget = drawn if k == "drawn" else places if k == "as Places" else k*need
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
    maps = pt.frames(args.data)
    rungs = load_rungs(folder)
    kills = load_kills(folder)
    walk_path = load_path(folder, all_points=True)
    soft_by_life = load_soft(folder)
    summary = {}
    with (folder/"fusion-scores.csv").open("w", newline="") as f:
        w = csv.writer(f)
        w.writerow(("cut", "npc", "map", "open_world", "harvest_lives", "method", "sample", "size", "day",
                    "lines", "hits", "needed_cells", "drawn_cells"))
        for cut in sorted(set(args.cut)):
            score_cut(args, cut, w, summary, lives, tracks, deaths, maps, rungs,
                      kills=kills, walk_path=walk_path, soft_by_life=soft_by_life)
            f.flush()
    with (folder/"fusion-cuts.json").open("w") as f:
        json.dump(summary, f, indent=1, default=str)


def summarize(args):
    """Pooled recall per cut, sample, method and size, with a whole-day bootstrap (2000
    resamples of the held-out days), leave-one-day-out ranges, one vote per pair, and
    the pairs each method can draw at all; also by group and for the largest pairs; and the
    fused method's gain over each other method on the same resampled days (fusion-gains.csv)."""
    import random
    rows = defaultdict(lambda: defaultdict(lambda: [0, 0.0]))   # key -> day -> [lines, hits]
    pair_rows = defaultdict(lambda: [0, 0.0])
    drawn = defaultdict(set)
    pairs_all = defaultdict(set)
    meta = {}
    with (args.dir/"fusion-scores.csv").open(newline="") as f:
        for r in csv.DictReader(f):
            pair = (int(r["npc"]), int(r["map"]))
            meta[r["cut"], pair] = (r["open_world"] == "1", int(r["harvest_lives"]))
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
                       if (c, s, m, z) == key[:4] and n and (group == "all pairs" or _in_group(meta[c, p], p, group)))
        out.append(dict(cut=cut, sample=sample, method=method, size=size, group=group, lines=tot[0],
                        hits=round(tot[1], 1), recall=round(tot[1]/tot[0], 4) if tot[0] else None,
                        ci_lo=round(boots[49], 4), ci_hi=round(boots[1949], 4),
                        lodo_lo=round(min(lodo), 4) if lodo else None, lodo_hi=round(max(lodo), 4) if lodo else None,
                        days=len(ds), pairs=len(votes), vote_median=round(median(votes), 4) if votes else None,
                        vote_p90=round(quantiles(votes, (.9,))[0], 4) if votes else None,
                        drawn_pairs=len({p for p in drawn[cut, sample, method] if group == "all pairs" or _in_group(meta[cut, p], p, group)})))
    write_csv(args.dir/"fusion-summary.csv", out)
    diffs = []
    for (cut, sample, method, size, group), days in sorted(rows.items()):
        if method != "fused":
            continue
        for other in ("Places", "logged cells", "smoothed log"):
            od = rows[cut, sample, other, size, group]
            ds = sorted(days)

            def gain(pick):
                n = sum(days[d][0] for d in pick)
                return (sum(days[d][1] for d in pick) - sum(od[d][1] for d in pick))/n if n else 0
            boots = sorted(gain([ds[rnd.randrange(len(ds))] for _ in ds]) for _ in range(2000))
            diffs.append(dict(cut=cut, sample=sample, size=size, group=group, against=other,
                              gain=round(gain(ds), 4), ci_lo=round(boots[49], 4), ci_hi=round(boots[1949], 4),
                              days_ahead=sum(days[d][1] > od[d][1] for d in ds), days=len(ds)))
    write_csv(args.dir/"fusion-gains.csv", diffs)
    big = []
    for (cut, sample), ps in pairs_all.items():
        sizes = {p: pair_rows[(cut, sample, "Places", "1", p)][0] for p in ps}
        for p in sorted(ps, key=lambda p: -sizes[p])[:12]:
            row = dict(cut=cut, sample=sample, npc=p[0], map=p[1], lines=sizes[p], harvest_lives=meta[cut, p][1])
            for m in ("Places", "logged cells", "smoothed log", "fused"):
                for z in ("1", "10", "as Places", "drawn"):
                    n, h = pair_rows[(cut, sample, m, z, p)]
                    row[f"{m} {z}x" if z.isdigit() else f"{m} {z}"] = round(h/n, 3) if n else None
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
    for a in ("dir", "truth", "data", "through-chunk"):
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
