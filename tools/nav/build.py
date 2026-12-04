"""Our walking maps, built from the client's terrain: one cached result per map tile.

    python tools/nav/build.py <map id> [tx ty] [--sub N] [--jobs N] [--force]

Reads the game's files (casc.py, geometry.py), finds where a player can stand (surfaces.py)
and keeps each tile's result in %LOCALAPPDATA%\\wow-companion\\nav\\<build>\\<map>-<sub>\\<tx>_<ty>.npz.
A tile already built is skipped. Needs numpy and scipy (the developers' Python, not -I).
"""
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import gamedata  # noqa: E402
import numpy as np  # noqa: E402

import casc  # noqa: E402
import geometry  # noqa: E402
import places  # noqa: E402
import surfaces  # noqa: E402

_state = {}


def folder(version, map_id, sub):
    return os.path.join(casc.HOME, version, "%d-%d" % (map_id, sub))


def setup(map_id):
    if "storage" not in _state:
        s = _state["storage"] = casc.Storage()
        gamedata.BUILD = s.version
        _state["kinds"] = geometry.Liquids(gamedata.table("LiquidType"), gamedata.table("LiquidMaterial"), gamedata.table("LiquidObject"))
        _state["models"] = geometry.Models(s)
        _state["wdt"] = {}
    if map_id not in _state["wdt"]:
        row = next(r for r in gamedata.table("Map") if int(r["ID"]) == map_id)
        _state["wdt"][map_id] = geometry.tiles(_state["storage"], int(row["WdtFileDataID"]))
        _state["seeds", map_id] = places.seeds(map_id)
    return _state["storage"], _state["wdt"][map_id]


def one(job):
    map_id, tx, ty, sub, force = job
    start = time.time()
    storage, tiles = setup(map_id)
    path = os.path.join(folder(storage.version, map_id, sub), "%d_%d.npz" % (tx, ty))
    if os.path.exists(path) and not force:
        return tx, ty, 0.0, None
    tile = geometry.Tile(storage, tiles[(tx, ty)], _state["models"], _state["kinds"])
    cx, cy = geometry.corner(tx, ty)
    x0, y0 = cx - geometry.TILE, cy - geometry.TILE
    seeds = [p for p in _state["seeds", map_id] if x0 <= p[0] < cx and y0 <= p[1] < cy]
    out = surfaces.build(tile, x0, y0, sub, seeds)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    np.savez_compressed(path + ".part.npz", **out)
    os.replace(path + ".part.npz", path)
    return tx, ty, time.time() - start, out["stats"]


def low():
    try:
        import ctypes
        ctypes.windll.kernel32.SetPriorityClass(ctypes.windll.kernel32.GetCurrentProcess(), 0x4000)  # below normal
    except Exception:
        pass


def report(results, total, start):
    done = built = 0
    for tx, ty, seconds, stats in results:
        done += 1
        if stats is not None:
            built += 1
            if total == 1 or built % 50 == 0:
                print("%d/%d  tile %d_%d %.1fs  triangles %d hits %d nodes %d steps %d links %d  (%.0fs)" % ((done, total, tx, ty, seconds) + tuple(stats) + (time.time() - start,)), flush=True)
    print("%d tiles, %d built, %.0fs" % (done, built, time.time() - start))


def main(argv):
    opts = {"--sub": surfaces.SUB, "--jobs": 2}
    args = []
    force = False
    it = iter(argv)
    for a in it:
        if a in opts:
            opts[a] = int(next(it))
        elif a == "--force":
            force = True
        else:
            args.append(a)
    map_id = int(args[0])
    storage, tiles = setup(map_id)
    wanted = sorted(tiles) if len(args) < 3 else [(int(args[1]), int(args[2]))]
    jobs = [(map_id, tx, ty, opts["--sub"], force) for tx, ty in wanted]
    start = time.time()
    if opts["--jobs"] > 1 and len(jobs) > 1:
        import multiprocessing
        with multiprocessing.Pool(opts["--jobs"], initializer=low) as pool:
            report(pool.imap_unordered(one, jobs, chunksize=4), len(jobs), start)
    else:
        report(map(one, jobs), len(jobs), start)


if __name__ == "__main__":
    main(sys.argv[1:])
