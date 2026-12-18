"""Replay the production navigation HUD offline. Run with --help for inputs."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import plan_replay


def _built(crate, *target):
    """crate's release build (through wc-dev cargo: its job limits and two jobs) -> its target folder"""
    subprocess.run([str(ROOT / "crates" / "wc-dev" / "target" / "release" / "wc-dev.exe"), "cargo", "build", "--release",
                    "--locked", "--offline", "--quiet", "--manifest-path", str(ROOT / "crates" / crate / "Cargo.toml"),
                    *target], check=True)
    return ROOT / "crates" / crate / "target" / "release"


def _walkedpath_regions():
    exe = ROOT / "crates" / "wc-nav" / "target" / "release" / "wc-nav.exe"
    if not exe.is_file():
        _built("wc-nav")
    raw = subprocess.check_output([str(exe), "walkedpath-regions"])
    return {int(k): tuple(v) for k, v in json.loads(raw).items()}


def _walkedpath_ground(maps, r):
    reg = maps.get(r.get("map"))
    if not reg or r.get("x") is None or r.get("y") is None:
        return None
    c, box = reg
    wide, tall = box[4] - box[1], box[3] - box[0]
    return c, box[3] - r["y"] / 1000.0 * tall, box[4] - r["x"] / 1000.0 * wide, r.get("z"), max(wide, tall) / 2000.0 * 1.5


def walks():
    """One uninterrupted breadcrumb sequence ending at a recorded service window."""
    import compendium

    maps = _walkedpath_regions()
    path = []
    speed = {}
    side = None
    for number, (kind, event) in enumerate(compendium.events(compendium.journal()[1])):
        if kind in ("ride", "jump", "back", "flew", "instance"):
            path.clear()
            continue
        if kind not in ("at", "session", "speed", "interaction"):
            continue
        if kind == "at":
            # Skip nameplate rows, which can dwarf the position.
            line, schema, began = event
            fields = compendium.BEFORE.get(schema, {}).get(kind, compendium.FIELDS[kind])
            if "ms" not in fields:
                path.clear()
                continue
            n = fields.index("ms") + 3
            event = (" ".join(line.split(" ", n)[:n]), schema, began)
        r = compendium.decode(event)
        if kind == "session":
            if r.get("start") != "chunk":
                path.clear()
                speed = {}
            side = r.get("faction")
            continue
        if kind == "speed":
            speed = r
            if r.get("ghost"):
                path.clear()
            continue
        if kind == "interaction":
            pos = r.get("inst"), r.get("north"), r.get("west")
        else:
            pos = _walkedpath_ground(maps, r)
        if not pos or pos[0] not in (0, 1, 2991) or None in pos[:3] or not r.get("ms"):
            path.clear()
            continue
        if path and (r["ms"] <= path[-1]["ms"] or pos[0] != path[-1]["c"]):
            path.clear()
        point = dict(c=pos[0], x=pos[1], y=pos[2], z=r.get("z"), ze=r.get("ze"), ms=r["ms"],
                     run=speed.get("run") or plan_replay.RUN, swim=speed.get("swim") or plan_replay.SWIM)
        if kind == "interaction":
            if path and any((p["x"], p["y"]) != pos[1:3] for p in path):
                yield dict(name=f'{r["what"]}-{number}', side=side, samples=path + [point])
            path.clear()
        path.append(point)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("trips", nargs="*", help="exact names, default all")
    ap.add_argument("--capture", type=Path, help="save verified Harvest walks to a new private JSON file and exit")
    ap.add_argument("--walks", type=Path, help="include saved walks")
    ap.add_argument("--json", type=Path, help="write detailed scores")
    ap.add_argument("--list", action="store_true")
    args = ap.parse_intermixed_args()
    os.chdir(ROOT)
    if args.capture:
        rows = list(walks())
        with args.capture.open("x") as out:
            json.dump(rows, out)
        print(len(rows), "walks", sum(len(r["samples"]) for r in rows), "positions")
        return
    rows = json.loads(args.walks.read_text()) if args.walks else []
    payload = plan_replay.native(rows=rows, names=args.trips, listing=args.list, out=str(args.json) if args.json else "")
    exe = _built("wowsim-core", "--example", "nav_experience") / "examples" / "nav_experience.exe"
    return subprocess.run([str(exe)], input=json.dumps(payload).encode()).returncode


if __name__ == "__main__":
    sys.exit(main())
