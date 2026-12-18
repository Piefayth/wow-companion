"""Score Places against positioned Forever combat-log lines, offline.

Run with python -I tools/guard.py tools/places_truth.py. 'extract' snapshots
complete log lines into a name-free CSV. 'score' uses only that CSV, archived
Harvest chunks, shipped walking maps and local client tables.

The clock below is calibrated to the two observed December 2026 uptimes.
Example (paths are local directories or files):
    extract --logs LOGS --prefixes SNAPSHOT.json --data BUILD --truth positions.csv
    score --truth positions.csv --data BUILD --through-chunk CHUNKS/1059.txt --out RESULTS
"""
import argparse
import calendar
import csv
from hashlib import sha256
import json
import math
import sys
from collections import Counter, defaultdict
from bisect import bisect_left, bisect_right
from datetime import date
from functools import lru_cache
from itertools import accumulate
from pathlib import Path
from statistics import median
from typing import NamedTuple

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sim_places


class Frame(NamedTuple):
    instance: int
    north: float
    west: float
    width: float
    height: float


def frames(data):
    assignments = defaultdict(list)
    with (data / "UiMapAssignment.csv").open(encoding="utf-8-sig") as src:
        for r in csv.DictReader(src):
            assignments[int(r["UiMapID"])].append(r)
    result = {}
    for ui, rows in assignments.items():
        r = rows[0]
        bounds = [float(r[k]) for k in ("UiMin_0", "UiMin_1", "UiMax_0", "UiMax_1")]
        if len(rows) == 1 and bounds == [0, 0, 1, 1]:
            south, east, _, north, west, _ = (float(r[f"Region_{i}"]) for i in range(6))
            if west > east and north > south:
                result[ui] = Frame(int(r["MapID"]), north, west, west-east, north-south)
    return result


@lru_cache(None)
def midnight(day, zone):
    month, day, year = map(int, day.split(b"/"))
    return calendar.timegm(date(year, month, day).timetuple()) - int(zone) * 3600


def timestamp(raw):
    day, clock = raw.split()
    return (midnight(day, clock[12:]) + int(clock[:2])*3600 + int(clock[3:5])*60
            + int(clock[6:8]) + int(clock[9:12])/1000)


DAMAGE = {"SWING_DAMAGE": 0, "RANGE_DAMAGE": 3, "SPELL_DAMAGE": 3, "SPELL_PERIODIC_DAMAGE": 3,
          "DAMAGE_SPLIT": 3, "DAMAGE_SHIELD": 3, "ENVIRONMENTAL_DAMAGE": 1}
HEAL = {"SPELL_HEAL": 3, "SPELL_PERIODIC_HEAL": 3}


def creature_id(guid):
    """A creature's or vehicle's ID from its GUID, else None."""
    parts = guid.split("-")
    if len(parts) == 7 and parts[0] in ("Creature", "Vehicle") and parts[5].isdigit():
        return parts[5]
    return None


def world_actor(fields, guid):
    """A GUID alone never proves control. Require the NPC bit and exclude ControlPlayer."""
    npc = creature_id(guid)
    if not npc:
        return None
    flags = [fields[i+2] for i in (1, 5) if fields[i] == guid and len(fields) > i+2]
    try:
        if flags and all(int(f, 16) & 0x300 == 0x200 for f in flags):
            return npc
    except ValueError:
        return None


DIGEST_BLOCK = 1 << 20


class Chain:
    def __init__(self, link=b""):
        self.link = link
        self.tail = bytearray()

    def update(self, data):
        self.tail += data
        whole = len(self.tail) - len(self.tail) % DIGEST_BLOCK
        if whole:
            with memoryview(self.tail) as view:
                for at in range(0, whole, DIGEST_BLOCK):
                    self.link = sha256(self.link + view[at:at + DIGEST_BLOCK]).digest()
            del self.tail[:whole]

    def hexdigest(self):
        return sha256(self.link + self.tail).hexdigest()


def prefix_hash(src, size, chain=None):
    """The digest of src's next `size` bytes, continuing `chain` when given."""
    if not isinstance(size, int) or size < 0:
        raise ValueError(f"{src.name}: invalid cursor")
    chain = chain or Chain()
    while size:
        data = src.read(min(size, DIGEST_BLOCK))
        if not data:
            raise ValueError(f"{src.name} is shorter than its indexed prefix")
        chain.update(data)
        size -= len(data)
    return chain


# Prefix lengths and block ownership validated in the December sync's
# event-ownership.csv. The block can belong to a vehicle with a zero source.
BLOCK = {ev: 9 + prefix for ev, prefix in DAMAGE.items()}
BLOCK["SWING_DAMAGE_LANDED"] = 9
BLOCK["ENVIRONMENTAL_DAMAGE"] = 9  # the environmental cause follows the block in Forever v22
BLOCK.update(dict.fromkeys((*HEAL, "SPELL_CAST_SUCCESS", "SPELL_DRAIN",
                           "SPELL_PERIODIC_DRAIN", "SPELL_PERIODIC_LEECH", "SPELL_ENERGIZE",
                           "SPELL_PERIODIC_ENERGIZE"), 12))
ATTACK = (set(DAMAGE) - {"ENVIRONMENTAL_DAMAGE"}) | {
    "SWING_DAMAGE_LANDED", "SWING_MISSED", "RANGE_MISSED", "SPELL_MISSED",
    "SPELL_PERIODIC_MISSED", "DAMAGE_SHIELD_MISSED", "SPELL_INTERRUPT", "SPELL_ABSORBED",
    "SPELL_INSTAKILL", "PARTY_KILL", "SPELL_DRAIN", "SPELL_PERIODIC_DRAIN", "SPELL_PERIODIC_LEECH"}
POSITION_FIELDS = ("npc", "map", "epoch", "world_x", "world_y", "east_yd", "south_yd",
                   "fight", "repeated_fixed", "attack_free_segment", "guid_world_map",
                   "fight_start", "first_attack_epoch")


def positions(lines, maps):
    """Use GUIDs only within one recording segment, including third-party attacks.

    A repeated fixed sample requires different times and exact XY agreement
    across all this unit's positioned lines on this map in the segment.
    """
    points = defaultdict(list)
    hits = defaultdict(set)
    deaths = defaultdict(list)

    def finish():
        for guid, rows in points.items():
            npc = int(creature_id(guid))
            world_map = int(guid.split("-")[3])
            first_attack = min(hits[guid], default=None)
            endpoints = sorted(deaths[guid])
            started = set()
            by_map = defaultdict(set)
            times = defaultdict(set)
            for t, ui, x, y in rows:
                by_map[ui].add((x, y))
                times[ui].add(t)
            for t, ui, x, y in rows:
                frame = maps.get(ui)
                east, south = (frame.west-y, frame.north-x) if frame else (None, None)
                fight = t in hits[guid]
                life = bisect_left(endpoints, t)
                start = fight and life not in started
                if start:
                    started.add(life)
                fixed = len(by_map[ui]) == 1 and len(times[ui]) > 1
                yield (npc, ui, t, x, y, east, south, int(fight), int(fixed),
                       int(first_attack is None), world_map, int(start), first_attack)
        points.clear()
        hits.clear()
        deaths.clear()

    advanced = False
    for raw in lines:
        when, sep, body = raw.partition(b"  ")
        if not sep:
            continue
        event = body.partition(b",")[0].decode("ascii")
        if event == "COMBAT_LOG_VERSION":
            yield from finish()
            fields = body.rstrip().split(b",")
            if fields[1] != b"22":
                raise ValueError("unsupported combat-log version")
            advanced = dict(zip(fields[2::2], fields[3::2])).get(b"ADVANCED_LOG_ENABLED") == b"1"
            continue
        if not advanced or (b"Creature-" not in body and b"Vehicle-" not in body):
            continue
        if event not in BLOCK and event not in ATTACK and event not in ("UNIT_DIED", "UNIT_DESTROYED"):
            continue
        f = next(csv.reader([body.decode("utf-8", "replace").rstrip()]))
        t = timestamp(when)
        src, dst = f[1], f[5]
        if event in ("UNIT_DIED", "UNIT_DESTROYED"):
            deaths[dst].append(t)
        if event in ATTACK and src != dst and "0000000000000000" not in (src, dst):
            for guid in (src, dst):
                if creature_id(guid):
                    hits[guid].add(t)
        ix = BLOCK.get(event)
        if ix is not None and creature_id(f[ix]):
            points[f[ix]].append((t, int(f[ix+16]), float(f[ix+14]), float(f[ix+15])))
    yield from finish()


def prefix(stream, size):
    while size > 0:
        line = stream.readline(size)
        if not line.endswith(b"\n"):
            break
        size -= len(line)
        yield line


def extract(args):
    maps = frames(args.data)
    sizes = ({p.name: p.stat().st_size for p in sorted(args.logs.glob("WoWCombatLog-*.txt"))}
             if not args.prefixes else json.loads(args.prefixes.read_text()))
    if not sizes:
        raise ValueError("no combat logs")
    counts = Counter()
    with args.truth.open("w", newline="", encoding="ascii") as dest:
        writer = csv.writer(dest)
        writer.writerow(POSITION_FIELDS)
        for name, size in sizes.items():
            with (args.logs / name).open("rb") as src:
                if src.seek(0, 2) < size:
                    raise ValueError(f"{name} shorter than snapshot")
                src.seek(0)
                for row in positions(prefix(src, size), maps):
                    writer.writerow(row)
                    counts[row[0], row[7]] += 1
    print(len(sizes), "files,", len({npc for npc, fight in counts}), "kinds,",
          sum(counts.values()), "positions,", sum(n for (_, fight), n in counts.items() if fight), "in witnessed combat")


# December sync, timing.py: boot boundary, log-minus-client origins, and
# the whole-second drift fit outside a scope's first and last edge anchors.
BOOT = 1796832759
CALIBRATION = ((1794711866.37, 1796340042, -2.3875448986845513e-5, -15.899595518801682),
               (1796832296.35, BOOT, -2.4758849425428012e-5, -8.281792868656176))


class Exposure:
    """Observed parts of open plate visits, unioned by kind and map across lives."""

    def __init__(self):
        self.open = {}
        self.spans = defaultdict(list)
        self.anchors = defaultdict(lambda: defaultdict(set))
        self.seconds = defaultdict(set)
        self.end = -math.inf

    def record(self, rec, at, _, reach, scope, events):
        if rec.ms is not None:
            origin = CALIBRATION[at >= BOOT][0]
            self.anchors[scope][at].add(origin + rec.ms/1000 - at)
            self.end = max(self.end, origin + rec.ms/1000)
        else:
            self.seconds[scope].add(at)
        if rec.kind in ("layer", "instance") or (rec.kind == "session" and
                (rec.start != "chunk" or rec.instance not in (None, "none"))):
            self.open.clear()
        if rec.kind != "edge" or rec.life is None:
            return
        key = scope, rec.life
        prev = self.open.pop(key, None)
        if rec.loading or rec.dead or rec.map is None or rec.npc is None:
            return
        pair = int(rec.npc), int(rec.map)
        now = scope, at, rec.ms
        spans = self.spans[pair]
        if rec.edge == "in":
            self.open[key] = pair, now
        elif prev and prev[0] == pair:
            spans.append((prev[1], now))
            if rec.edge != "out":
                self.open[key] = pair, now
        spans.append((now, now))

    def finish(self):
        curves = {}
        for scope, anchors in self.anchors.items():
            ts = sorted(anchors)
            curves[scope] = ts, [median(anchors[t]) for t in ts]

        def clock(row):
            scope, at, ms = row
            origin, ref, slope, intercept = CALIBRATION[at >= BOOT]
            if ms is not None:
                return origin + ms/1000
            ts, offsets = curves.get(scope, ([], []))
            if ts and ts[0] <= at <= ts[-1]:
                i = bisect_left(ts, at)
                if ts[i] == at:
                    return at + offsets[i]
                w = (at-ts[i-1]) / (ts[i]-ts[i-1])
                return at + offsets[i-1]*(1-w) + offsets[i]*w
            return at + (at-ref)*slope + intercept

        for scope, times in self.seconds.items():
            self.end = max(self.end, max(clock((scope, at, None)) for at in times))
        self.seconds.clear()
        self.windows = {}
        for pair, spans in self.spans.items():
            starts, ends = [], []
            for a, b in sorted((clock(a), clock(b)) for a, b in spans):
                if b < a:
                    continue
                if ends and a <= ends[-1]:
                    ends[-1] = max(ends[-1], b)
                else:
                    starts.append(a)
                    ends.append(b)
            self.windows[pair] = starts, ends
        self.spans.clear()
        self.anchors.clear()

    def covered(self, pair, t):
        starts, ends = self.windows.get(pair, ([], []))
        i = bisect_right(starts, t) - 1
        return i >= 0 and t <= ends[i]


def replay(data, last_chunk, before=None):
    """Feed serialized chunks to Records and Checklist's production record dispatch.

    Only the client APIs used by the offline fold and ground reader are supplied.
    Walk.lua loads its shipped data parts on demand.
    """
    lua = sim_places.luagame.runtime()
    _, records, _ = sim_places.load(lua)
    root = Path(sim_places.ADDON).parent
    g = lua.globals()
    maps = frames(data)
    with (data / "UiMap.csv").open(encoding="utf-8-sig") as src:
        types = {int(r["ID"]): int(r["Type"]) for r in csv.DictReader(src)}
    with (data / "Map.csv").open(encoding="utf-8-sig") as src:
        world = {int(r["ID"]) for r in csv.DictReader(src) if r["InstanceType"] == "0"}
    world_zones = {ui for ui, f in maps.items() if types.get(ui, 0) >= 3 and f.instance in world}
    parts = {p.parent.name: p for p in root.glob("WowCompanion_Walk*/*.lua")}
    g.mapInfo = lambda m: lua.table_from({"mapType": types[m]}) if m in types else None
    g.mapSize = lambda m: maps[m][3:] if m in maps else (None, None)
    g.mapOrigin = lambda m: maps[m][:3] if m in maps else (None, None, None)
    lua.execute(sim_places.luagame.ENCODING)
    lua.execute("""
        local function noop() end
        WC = { Travel = {}, Slice = noop } -- (no runner: no slice of Background's)
        Harvest.Chunks, Harvest.On = noop, noop
        HarvestChecklist.Game = { CVar = noop, MapInfo = mapInfo, MapSize = mapSize, MapOrigin = mapOrigin }
        Enum = { UIMapType = { Zone = 3 }, CompressionMethod = { Zlib = 1 } }
        InCombatLockdown = function() return false end
        debugprofilestop = CPU_MS
        CreateFrame = function() return { SetScript = noop, RegisterEvent = noop } end
    """)
    lua.execute(sim_places.luagame.SAVED)
    lua.execute((root / "WowCompanion_Travel/Walk.lua").read_bytes())
    game = g.WC.Travel.Game
    game.CanLoad = parts.__contains__
    game.LoadAddOn = lambda name: lua.execute(parts[name].read_bytes()) or True
    for name in ("Checklist", "Creatures", "Book"):
        lua.execute((root / "Harvest_Checklist" / (name + ".lua")).read_bytes())
    c = g.HarvestChecklist
    exposure = Exposure()
    c.OnRecord(exposure.record, lua.table())
    fold = c.journal.fold
    if before is not None:
        fold = lua.eval("function(f, cut) return function(r, at) if at < cut then f(r, at) end end end")(fold, before)
    if not last_chunk.is_file() or not last_chunk.stem.isdigit() or last_chunk.suffix != ".txt":
        raise ValueError("specify the last numbered .txt chunk in the snapshot")
    chunks = sorted((p for p in last_chunk.parent.glob("*.txt")
                     if p.stem.isdigit() and int(p.stem) <= int(last_chunk.stem)), key=lambda p: int(p.stem))
    digest = sha256()
    for i, p in enumerate(chunks):
        if int(p.stem) != int(chunks[0].stem) + i:
            raise ValueError("archive has a missing chunk")
        body = p.read_bytes()
        if i:
            digest.update(b"\0")
        digest.update(body)
        records.Read(body, fold)
    exposure.finish()
    if before is not None and exposure.end >= before:
        raise ValueError("Harvest prefix overlaps the holdout on the calibrated log clock")
    print(len(chunks), "chunks, SHA-256", digest.hexdigest(), "last log epoch", exposure.end, flush=True)
    return lua, c, exposure, world_zones


class Display(NamedTuple):
    spots: list
    still: set
    sure: set
    weak: set
    areas: int
    movers: int


def display(lua, c, npc, ui):
    m = c.Map(ui)
    if not m:
        return Display([], set(), set(), set(), 0, 0)
    t, book, facts = c.Places, c.Book, c.Facts()
    pace = lua.eval("function() end")
    p = t.Places(facts, ui, m, npc, pace)
    if p.movers:
        tiers = t.Tiers(facts, ui, m, npc, p.movers, pace)
        if tiers:
            p.sure, p.weak = tiers.sure, tiers.weak
    drawn = book.Drawn(p, pace)
    return Display([(s.x, s.y, s.r) for s in p.spots.values()],
                   sim_places.squares_of(p.apart), sim_places.squares_of(p.sure),
                   sim_places.squares_of(drawn), len(book.Apart(p)), len(p.movers) if p.movers else 0)


def cell(x, y, step):
    return math.floor(x/step), math.floor(y/step)


def disc_cells(x, y, radius, step):
    """Cells with positive-area intersection with a pin disc; a point occupies one cell."""
    if radius == 0:
        return {cell(x, y, step)}
    cells = set()
    for i in range(math.floor((x-radius)/step), math.floor((x+radius)/step)+1):
        dx = max(i*step-x, 0, x-(i+1)*step)
        for j in range(math.floor((y-radius)/step), math.floor((y+radius)/step)+1):
            dy = max(j*step-y, 0, y-(j+1)*step)
            if dx*dx + dy*dy < radius*radius:
                cells.add((i, j))
    return cells


def assignments(spots, points):
    """Maximum-cardinality, minimum-total Euclidean distance. No acceptance cutoff."""
    from scipy.optimize import linear_sum_assignment
    from scipy.spatial.distance import cdist
    points = sorted(points)
    if not spots or not points:
        return {}
    d = cdist([s[:2] for s in spots], points)
    rows, cols = linear_sum_assignment(d)
    return {i: (*points[j], float(d[i, j])) for i, j in zip(rows, cols)}


def summarize(points, ground, spots, raster, step):
    occupied = Counter()
    hits = 0
    for (x, y), n in points.items():
        q = cell(x, y, step)
        occupied[q] += n
        if contains(q, x, y, ground, spots):
            hits += n
    total = occupied.total()
    return dict(lines=total, hits=hits, recall=hits/total if total else None, **footprint(occupied, raster))


def contains(q, x, y, ground, spots):
    return q in ground or any((cx-x)**2 + (cy-y)**2 <= r*r for cx, cy, r in spots)


def footprint(occupied, raster):
    grid_hits = sum(n for q, n in occupied.items() if q in raster)
    # Smallest empirical footprint capturing at least as many lines on the
    # same lattice. Repeated lines retain their weight in both coverages.
    target = (1 + bisect_left(list(accumulate(sorted(occupied.values(), reverse=True))), grid_hits)
              if grid_hits else 0)
    return dict(occupied_cells=len(occupied), shown_cells=len(raster), raster_hits=grid_hits,
                equal_coverage_cells=target, area_ratio=len(raster)/target if target else None)


SAMPLES = ("all", "fight", "no_fight", "covered", "other", "fight_covered", "fight_other",
           "no_fight_covered", "no_fight_other", "calm_candidate", "calm_candidate_covered",
           "calm_candidate_other", "unresolved", "after_archive", "open_world")


def distribution(out):
    strata, kinds = defaultdict(list), defaultdict(Counter)
    with (out/"scores.csv").open(newline="") as src:
        for r in csv.DictReader(src):
            if not int(r["lines"]):
                continue
            strata[r["tier"], r["sample"]].append(r)
            k = kinds[r["npc"], r["tier"], r["sample"]]
            k["lines"] += int(r["lines"])
            if r["frame"] == "1":
                k["scored"] += int(r["lines"])
                k["hits"] += int(r["hits"])
    with (out/"kinds.csv").open("w", newline="") as dest:
        w = csv.writer(dest)
        w.writerow(("npc", "tier", "sample", "lines", "scored_lines", "hits", "recall"))
        for (npc, tier, sample), k in kinds.items():
            w.writerow((npc, tier, sample, k["lines"], k["scored"], k["hits"],
                        k["hits"]/k["scored"] if k["scored"] else None))
    with (out/"distribution.csv").open("w", newline="") as dest:
        w = csv.writer(dest)
        w.writerow(("tier", "sample", "pairs", "kinds", "lines", "scored_pairs", "scored_lines",
                    "hits", "pooled_recall", "empty_pairs", "ratio_pairs",
                    "recall_p10", "recall_p50", "recall_p90", "ratio_p10", "ratio_p50", "ratio_p90"))
        for (tier, sample), rows in strata.items():
            scored = [r for r in rows if r["frame"] == "1"]
            scored_lines = sum(int(r["lines"]) for r in scored)
            hits = sum(int(r["hits"]) for r in scored)
            ratios = sorted(float(r["area_ratio"]) for r in scored if r["area_ratio"])
            recalls = sorted(float(r["recall"]) for r in scored)
            quantiles = [v[math.ceil(p*len(v))-1] if v else None
                         for v in (recalls, ratios) for p in (.1, .5, .9)]
            w.writerow((tier, sample, len(rows), len({r["npc"] for r in rows}), sum(int(r["lines"]) for r in rows),
                        len(scored), scored_lines, hits, hits/scored_lines if scored_lines else None,
                        sum(r["shown_cells"] == "0" for r in scored), len(ratios), *quantiles))


def score_maps(args):
    lua, c, exposure, world_zones = replay(args.data, args.through_chunk)
    step = c.Grid.SHAPE
    pairs = defaultdict(list)
    with args.truth.open(encoding="ascii", newline="") as src:
        for r in csv.DictReader(src):
            point = (float(r["east_yd"]), float(r["south_yd"])) if r["east_yd"] else None
            pairs[int(r["npc"]), int(r["map"])].append(
                (float(r["epoch"]), point, r["fight"] == "1", r["repeated_fixed"] == "1",
                 r["attack_free_segment"] == "1"))
    args.out.mkdir(parents=True, exist_ok=True)
    with (args.out/"scores.csv").open("w", newline="") as sf, (args.out/"spots.csv").open("w", newline="") as pf:
        score_writer = None
        spots_writer = csv.writer(pf)
        spots_writer.writerow(("npc", "map", "pin", "east_yd", "south_yd", "radius_yd", "nearest_yd",
                               "assigned_east", "assigned_south", "assigned_yd",
                               "fixed_east", "fixed_south", "fixed_yd"))
        for (npc, ui), rows in sorted(pairs.items()):
            d = display(lua, c, npc, ui)
            pins = set().union(*(disc_cells(*s, step) for s in d.spots))
            groups = {k: Counter() for k in SAMPLES}
            fixed = set()
            for epoch, xy, fight, repeated, quiet in rows:
                state = "fight" if fight else "no_fight"
                when = "covered" if exposure.covered((npc, ui), epoch) else "other"
                for sample in ("all", state, when, state + "_" + when):
                    groups[sample][xy] += 1
                if quiet:
                    groups["calm_candidate"][xy] += 1
                    groups["calm_candidate_" + when][xy] += 1
                elif not fight:
                    groups["unresolved"][xy] += 1
                if epoch > exposure.end:
                    groups["after_archive"][xy] += 1
                if xy and repeated and quiet:
                    fixed.add(xy)
            all_xy = groups["all"]
            if ui in world_zones:
                groups["open_world"] = all_xy
            available = None not in all_xy
            matched = assignments(d.spots, all_xy) if available else {}
            stationary = assignments(d.spots, fixed)
            for i, s in enumerate(d.spots):
                nearest = min((math.dist(s[:2], p) for p in all_xy if p is not None), default=None)
                blank = (None, None, None)
                spots_writer.writerow((npc, ui, i+1, *s, nearest, *matched.get(i, blank), *stationary.get(i, blank)))
            for tier, ground in (("full", d.weak), ("sure", d.still | d.sure)):
                raster = ground | pins
                for sample, points in groups.items():
                    metrics = summarize(points if available else {}, ground, d.spots, raster, step)
                    if not available:
                        metrics.update(lines=sum(points.values()), hits=None, occupied_cells=None,
                                       raster_hits=None, equal_coverage_cells=None)
                    result = dict(npc=npc, map=ui, tier=tier, sample=sample,
                                  frame=int(available), pins=len(d.spots), apart_areas=d.areas, movers=d.movers,
                                  fixed_sites=len(fixed), matched_fixed=len(stationary), **metrics)
                    if score_writer is None:
                        score_writer = csv.DictWriter(sf, fieldnames=result.keys())
                        score_writer.writeheader()
                    score_writer.writerow(result)
    distribution(args.out)
    print(len(pairs), "kind-map pairs written to", args.out)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    commands = cli.add_subparsers(required=True)
    read = commands.add_parser("extract")
    read.add_argument("--logs", type=Path, required=True)
    read.add_argument("--prefixes", type=Path, help="JSON filename-to-byte-count snapshot")
    read.add_argument("--data", type=Path, required=True, help="local gamedata build directory")
    read.add_argument("--truth", type=Path, required=True)
    read.set_defaults(run=extract)
    score = commands.add_parser("score")
    score.add_argument("--data", type=Path, required=True)
    score.add_argument("--truth", type=Path, required=True)
    score.add_argument("--through-chunk", type=Path, required=True, help="last numbered archive file, inclusive")
    score.add_argument("--out", type=Path, required=True)
    score.set_defaults(run=score_maps)
    args = cli.parse_args()
    args.run(args)


if __name__ == "__main__":
    main()
