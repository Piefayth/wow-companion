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


def main():
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = cli.add_subparsers(required=True)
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
