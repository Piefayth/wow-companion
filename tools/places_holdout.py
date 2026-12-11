"""Compare frozen Places drawings and observed 4 yd cells against subsequent log days.

Use places_truth.py extract with a frozen byte manifest first. Run under guard.py.
Each --cut is the first held-out date in the recording's fixed UTC-6 offset.
"""
import argparse
import csv
import sys
from collections import Counter, defaultdict
from dataclasses import dataclass, field
from datetime import date, datetime, time, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import places_truth as pt


ZONE = timezone(timedelta(hours=-6))


@dataclass
class Training:
    all: set = field(default_factory=set)
    start: set = field(default_factory=set)
    calm: set = field(default_factory=set)
    fights: int = 0


def split(truth, cut, step):
    training = defaultdict(Training)
    testing = defaultdict(lambda: defaultdict(lambda: (Counter(), Counter(), Counter())))
    omitted = Counter()
    with truth.open(newline="") as src:
        for r in csv.DictReader(src):
            t = float(r["epoch"])
            if not r["east_yd"]:
                omitted["train" if t < cut else "test"] += 1
                continue
            xy = float(r["east_yd"]), float(r["south_yd"])
            pair = int(r["npc"]), int(r["map"])
            start = r["fight_start"] == "1"
            if t < cut:
                m = training[pair]
                q = pt.cell(*xy, step)
                m.all.add(q)
                if start:
                    m.start.add(q)
                    m.fights += 1
                if not r["first_attack_epoch"] or float(r["first_attack_epoch"]) >= cut:
                    m.calm.add(q)
            else:
                day = datetime.fromtimestamp(t, ZONE).date()
                all_lines, calm_lines, starts = testing[pair][day]
                all_lines[xy] += 1
                if r["attack_free_segment"] == "1":
                    calm_lines[xy] += 1
                if start:
                    starts[xy] += 1
    return training, testing, omitted


def drawings(places, train):
    yield "Places", places.weak, places.spots
    yield "all", train.all, []
    yield "start", train.start, []
    yield "calm", train.calm, []
    yield "start+calm", train.start | train.calm, []
    yield "Places+all", places.weak | train.all, places.spots
    if places.weak or places.spots:
        yield "all if blank", places.weak, places.spots
    else:
        yield "all if blank", train.all, []


def score_cut(args, first_day, pairs, days):
    cut = datetime.combine(first_day, time(), ZONE).timestamp()
    lua, c, exposure, zones = pt.replay(args.data, args.through_chunk, before=cut)
    step = c.Grid.SHAPE
    train, test, omitted = split(args.truth, cut, step)
    print(first_day, len(test), "held-out pairs, unmapped", dict(omitted),
          "last Harvest record precedes cut by", cut-exposure.end, "s", flush=True)
    for (npc, ui), by_day in sorted(test.items()):
        m = train[npc, ui]
        places = pt.display(lua, c, npc, ui)
        pins = set().union(*(pt.disc_cells(*s, step) for s in places.spots))
        cells = {}
        occupied = Counter()
        for all_lines, _, _ in by_day.values():
            for xy, n in all_lines.items():
                cells[xy] = q = pt.cell(*xy, step)
                occupied[q] += n
        for name, ground, spots in drawings(places, m):
            hit = {xy for xy, q in cells.items() if pt.contains(q, *xy, ground, spots)}
            raster = ground | pins if spots else ground
            base = (first_day, npc, ui, int(ui in zones), m.fights, name)
            daily_rows = []
            for day, samples in sorted(by_day.items()):
                daily = []
                for counts in samples:
                    daily.extend((counts.total(), sum(v for xy, v in counts.items() if xy in hit)))
                daily_rows.append(daily)
                days.writerow((*base, day, *daily))
            area = pt.footprint(occupied, raster)
            pairs.writerow((*base, *map(sum, zip(*daily_rows)), area["shown_cells"],
                            area["raster_hits"], area["equal_coverage_cells"], area["area_ratio"]))


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    for arg in ("truth", "data", "through-chunk", "out"):
        cli.add_argument("--" + arg, type=Path, required=True)
    cli.add_argument("--cut", type=date.fromisoformat, action="append", required=True)
    args = cli.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    with (args.out/"holdout-pairs.csv").open("w", newline="") as pf, (args.out/"holdout-days.csv").open("w", newline="") as df:
        pairs, days = csv.writer(pf), csv.writer(df)
        base = ("cut", "npc", "map", "open_world", "train_fights", "rule")
        counts = ("lines", "hits", "calm", "calm_hits", "starts", "start_hits")
        pairs.writerow((*base, *counts, "shown_cells", "raster_hits", "equal_coverage_cells", "area_ratio"))
        days.writerow((*base, "day", *counts))
        for cut in sorted(set(args.cut)):
            score_cut(args, cut, pairs, days)


if __name__ == "__main__":
    main()
