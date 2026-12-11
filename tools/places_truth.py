"""Score Places against positioned Forever combat-log lines, offline.

Run with python -I tools/guard.py tools/places_truth.py. 'extract' snapshots
complete log lines into a name-free CSV. 'score' uses only that CSV, archived
Harvest chunks, shipped walking maps and local client tables.
"""
import argparse
import calendar
import csv
import hashlib
import json
import math
import sys
from collections import Counter, defaultdict
from bisect import bisect_left, bisect_right
from datetime import date
from functools import lru_cache
from pathlib import Path
from statistics import median
from typing import NamedTuple

sys.path.insert(0, str(Path(__file__).resolve().parent))
import combatlog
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


# Prefix lengths and block ownership validated in the December sync's
# event-ownership.csv. The block can belong to a vehicle with a zero source.
BLOCK = {ev: 9 + prefix for ev, prefix in combatlog.DAMAGE.items()}
BLOCK["SWING_DAMAGE_LANDED"] = 9
BLOCK["ENVIRONMENTAL_DAMAGE"] = 9  # the environmental cause follows the block in Forever v22
BLOCK.update(dict.fromkeys((*combatlog.HEAL, "SPELL_CAST_SUCCESS", "SPELL_DRAIN",
                           "SPELL_PERIODIC_DRAIN", "SPELL_PERIODIC_LEECH", "SPELL_ENERGIZE",
                           "SPELL_PERIODIC_ENERGIZE"), 12))
ATTACK = (set(combatlog.DAMAGE) - {"ENVIRONMENTAL_DAMAGE"}) | {
    "SWING_DAMAGE_LANDED", "SWING_MISSED", "RANGE_MISSED", "SPELL_MISSED",
    "SPELL_PERIODIC_MISSED", "DAMAGE_SHIELD_MISSED", "SPELL_INTERRUPT", "SPELL_ABSORBED",
    "SPELL_INSTAKILL", "PARTY_KILL", "SPELL_DRAIN", "SPELL_PERIODIC_DRAIN", "SPELL_PERIODIC_LEECH"}
POSITION_FIELDS = ("npc", "map", "epoch", "world_x", "world_y", "east_yd", "south_yd",
                   "fight", "repeated_fixed")


def positions(lines, maps):
    """Use GUIDs only within one recording segment, including third-party attacks.

    A repeated fixed sample requires different times and exact XY agreement
    across all this unit's positioned lines on this map in the segment.
    """
    points = defaultdict(list)
    hits = defaultdict(set)

    def finish():
        for (guid, ui), rows in points.items():
            npc = int(combatlog.creature_id(guid))
            first, x0, y0 = rows[0]
            fixed = any(t != first for t, x, y in rows) and all((x, y) == (x0, y0) for t, x, y in rows)
            frame = maps.get(ui)
            for t, x, y in rows:
                east, south = (frame.west-y, frame.north-x) if frame else (None, None)
                yield npc, ui, t, x, y, east, south, int(t in hits[guid]), int(fixed)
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
            fields = body.rstrip().split(b",")
            if fields[1] != b"22":
                raise ValueError("unsupported combat-log version")
            advanced = dict(zip(fields[2::2], fields[3::2])).get(b"ADVANCED_LOG_ENABLED") == b"1"
            continue
        if not advanced or (b"Creature-" not in body and b"Vehicle-" not in body):
            continue
        if event not in BLOCK and event not in ATTACK:
            continue
        f = next(csv.reader([body.decode("utf-8", "replace").rstrip()]))
        t = timestamp(when)
        src, dst = f[1], f[5]
        if event in ATTACK and src != dst and "0000000000000000" not in (src, dst):
            for guid in (src, dst):
                if combatlog.creature_id(guid):
                    hits[guid].add(t)
        ix = BLOCK.get(event)
        if ix is not None and combatlog.creature_id(f[ix]):
            points[f[ix], int(f[ix+16])].append((t, float(f[ix+14]), float(f[ix+15])))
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
        self.last_record = None

    def record(self, rec, at, _, reach, scope, events):
        self.last_record = scope, at, rec.ms
        if rec.ms is not None:
            origin = CALIBRATION[at >= BOOT][0]
            self.anchors[scope][at].add(origin + rec.ms/1000 - at)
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

        self.end = clock(self.last_record)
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


def replay(data, archive):
    """Feed serialized chunks to Records and Checklist's production record dispatch.

    Only the client APIs used by the offline fold and ground reader are supplied.
    Walk.lua loads its own shipped data parts on demand through C_AddOns.
    """
    lua = sim_places.luagame.runtime()
    grid, records, places = sim_places.load(lua)
    root = Path(sim_places.ADDON).parent
    g = lua.globals()
    maps = frames(data)
    with (data / "UiMap.csv").open(encoding="utf-8-sig") as src:
        types = {int(r["ID"]): int(r["Type"]) for r in csv.DictReader(src)}
    parts = {p.parent.name: p for p in root.glob("WowCompanion_Walk*/*.lua")}
    g.loadPart = lambda name: lua.execute(parts[name].read_bytes()) or True
    g.hasPart = lambda name: name if name in parts else None
    g.mapInfo = lambda m: lua.table_from({"mapType": types[m]}) if m in types else None
    g.mapSize = lambda m: maps[m][3:] if m in maps else (None, None)
    g.mapOrigin = lambda m: maps[m][:3] if m in maps else (None, None, None)
    lua.execute(sim_places.luagame.ENCODING)
    lua.execute("""
        local function noop() end
        WC = { Travel = {}, Saved = noop }
        Harvest.Chunks, Harvest.On = noop, noop
        HarvestChecklist.Game = { CVar = noop, MapInfo = mapInfo, MapSize = mapSize, MapOrigin = mapOrigin }
        Enum = { UIMapType = { Zone = 3 }, CompressionMethod = { Zlib = 1 } }
        C_AddOns = { GetAddOnInfo = hasPart, LoadAddOn = loadPart }
        InCombatLockdown = function() return false end
        debugprofilestop = CPU_MS
        CreateFrame = function() return { SetScript = noop, RegisterEvent = noop } end
    """)
    for name in ("WowCompanion_Travel/Walk", "Harvest_Checklist/Checklist",
                 "Harvest_Checklist/Creatures", "Harvest_Checklist/Book"):
        lua.execute((root / (name + ".lua")).read_bytes())
    c = g.HarvestChecklist
    exposure = Exposure()
    c.OnRecord(exposure.record, lua.table())
    chunks = sorted(archive.glob("[0-9]*.txt"), key=lambda p: int(p.stem))
    if not chunks:
        raise ValueError("archive has no numbered chunks")
    digest = hashlib.sha256()
    for i, p in enumerate(chunks):
        if int(p.stem) != int(chunks[0].stem) + i:
            raise ValueError("archive has a missing chunk")
        body = p.read_bytes()
        if i:
            digest.update(b"\0")
        digest.update(body)
        records.Read(body, c.journal.fold)
    exposure.finish()
    print(len(chunks), "chunks, SHA-256", digest.hexdigest(), "last log epoch", exposure.end, flush=True)
    return lua, c, exposure


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    commands = cli.add_subparsers(required=True)
    read = commands.add_parser("extract")
    read.add_argument("--logs", type=Path, required=True)
    read.add_argument("--prefixes", type=Path, help="JSON filename-to-byte-count snapshot")
    read.add_argument("--data", type=Path, required=True, help="local gamedata build directory")
    read.add_argument("--truth", type=Path, required=True)
    read.set_defaults(run=extract)
    args = cli.parse_args()
    args.run(args)


if __name__ == "__main__":
    main()
