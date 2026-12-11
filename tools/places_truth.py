"""Score Places against positioned Forever combat-log lines, offline.

Run with python -I tools/guard.py tools/places_truth.py. 'extract' snapshots
complete log lines into a name-free CSV. 'score' uses only that CSV, archived
Harvest chunks, shipped walking maps and local client tables.
"""
import argparse
import calendar
import csv
import json
import math
import sys
from collections import Counter, defaultdict
from datetime import date
from functools import lru_cache
from pathlib import Path
from typing import NamedTuple

sys.path.insert(0, str(Path(__file__).resolve().parent))
import combatlog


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
