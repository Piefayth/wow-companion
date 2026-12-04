"""Which of a map's surfaces a walk from where players arrive gets to: the tiles joined, then one search.

    python tools/nav/reach.py <map id> [--sub N]     joins the built tiles (build.py), prints the counts,
                                                     writes <map>-<sub>/levels.npz beside them

    levels(map id, sub) -> {(tx, ty): {"cell", "z", "zmin", "zmax", "kind", "reached"}}: each tile's
        levels (surfaces.py: a cell's surfaces, sorted by cell then height), reached True where a walk
        from a seed (places.py) gets to one of the level's nodes, dropping at most surfaces.DROP.

Each tile was worked out with a margin of its neighbours' samples (surfaces.build), so its walk
components and drops already hold the steps over its edge: tiles join where a margin's node is the
neighbour's own node of that sample, into the map's components; drops are one-way edges between them;
the search is breadth first from the seeds' components.
"""
import os
import sys

import numpy as np
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import breadth_first_order, connected_components

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import casc  # noqa: E402
import surfaces  # noqa: E402
from surfaces import K, ZOFF  # noqa: E402

SAME = 0.02  # yards: one sample worked out in two tiles


def folder(map_id, sub, version=None):
    version = version or casc.Storage().version
    return os.path.join(casc.HOME, version, "%d-%d" % (map_id, sub))


def _key(i, j, z):
    return (i * 65536 + j) * K + z + ZOFF


def solve(tiles, trace=None, sub=surfaces.SUB):
    """tiles: {(tx, ty): a tile's result}. -> {(tx, ty): reached (bool per level)}, counts."""
    S = 128 * sub
    base, total = {}, 0
    for key in sorted(tiles):
        base[key] = total
        total += int(tiles[key]["comps"][0])
    bands = {}
    for key, t in tiles.items():
        b = t["band"]
        k = _key(b[:, 0], b[:, 1], b[:, 2])
        order = np.argsort(k, kind="stable")
        bands[key] = (k[order], b[order, 3].astype(np.int64))
    wa, wb, da, db = [], [], [], []
    shared = matched = 0
    for (tx, ty), t in tiles.items():
        da.append(t["drops"][:, 0] + base[tx, ty])
        db.append(t["drops"][:, 1] + base[tx, ty])
        m = t["margin"]
        # a margin node is the neighbour's own: u rises north (ty falls), v rises west (tx falls)
        du, dv = np.floor_divide(m[:, 0], S).astype(np.int64), np.floor_divide(m[:, 1], S).astype(np.int64)
        for a in (-1, 0, 1):
            for b in (-1, 0, 1):
                other = (tx - b, ty - a)
                sel = np.flatnonzero((du == a) & (dv == b))
                if other not in tiles or not len(sel):
                    continue
                keys, comps = bands[other]
                want = _key(m[sel, 0] - a * S, m[sel, 1] - b * S, m[sel, 2])
                shared += len(sel)
                if not len(keys):
                    continue
                at = np.searchsorted(keys, want)
                found = np.zeros(len(sel), bool)
                for off in (-1, 0):
                    j = np.clip(at + off, 0, len(keys) - 1)
                    ok = np.abs(keys[j] - want) <= SAME
                    found |= ok
                    wa.append(m[sel[ok], 3].astype(np.int64) + base[tx, ty])
                    wb.append(comps[j[ok]] + base[other])
                matched += int(found.sum())
    wa, wb, da, db = (np.concatenate(v) if v else np.zeros(0, np.int64) for v in (wa, wb, da, db))
    n, label = connected_components(coo_matrix((np.ones(len(wa), np.int8), (wa, wb)), shape=(total, total)), directed=False)
    seeds = np.unique(np.concatenate([label[t["seeds"] + base[k]] for k, t in tiles.items()] + [np.zeros(0, np.int64)]).astype(np.int64))
    # one more node, the start, with an edge to every seed
    src = np.concatenate([label[da], np.full(len(seeds), n)])
    dst = np.concatenate([label[db], seeds])
    graph = coo_matrix((np.ones(len(src), np.int8), (src, dst)), shape=(n + 1, n + 1)).tocsr()
    order, before = breadth_first_order(graph, n, directed=True, return_predecessors=True)
    got = np.zeros(n + 1, bool)
    got[order] = True
    if trace is not None:
        trace.update(base=base, label=label, before=before, start=n, drops=(da, db), walks=(wa, wb))
    out = {}
    for key, t in tiles.items():
        comp_reached = got[label[base[key]:base[key] + int(t["comps"][0])]]
        reached = np.zeros(len(t["cell"]), bool)
        pairs = t["level_comp"]
        reached[pairs[comp_reached[pairs[:, 1]], 0]] = True
        out[key] = reached
    return out, {"tile components": total, "map components": n, "seed components": len(seeds), "reached components": int(got.sum()) - 1,
                 "margin nodes": shared, "of them the neighbour's own": matched}


def load_tiles(map_id, sub):
    f = folder(map_id, sub)
    tiles = {}
    for name in os.listdir(f):
        parts = name[:-4].split("_")
        if name.endswith(".npz") and len(parts) == 2 and parts[0].isdigit():
            with np.load(os.path.join(f, name)) as z:
                tiles[int(parts[0]), int(parts[1])] = {k: z[k] for k in z.files}
    return tiles


def levels(map_id, sub=surfaces.SUB, fresh=False):
    path = os.path.join(folder(map_id, sub), "levels.npz")
    if fresh or not os.path.exists(path):
        tiles = load_tiles(map_id, sub)
        reached, counts = solve(tiles, sub=sub)
        flat = {}
        for (tx, ty), t in tiles.items():
            for k in ("cell", "z", "zmin", "zmax", "kind"):
                flat["%d_%d_%s" % (tx, ty, k)] = t[k]
            flat["%d_%d_reached" % (tx, ty)] = reached[tx, ty]
        np.savez_compressed(path + ".part.npz", **flat)
        os.replace(path + ".part.npz", path)
        levels.counts = counts
    out = {}
    with np.load(path) as z:
        for name in z.files:
            tx, ty, k = name.split("_")
            out.setdefault((int(tx), int(ty)), {})[k] = z[name]
    return out


if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    sub = int(sys.argv[sys.argv.index("--sub") + 1]) if "--sub" in sys.argv else surfaces.SUB
    if "--sub" in sys.argv:
        args.remove(str(sub))
    lv = levels(int(args[0]), sub, fresh=True)
    n = sum(len(t["cell"]) for t in lv.values())
    r = sum(int(t["reached"].sum()) for t in lv.values())
    print("%d tiles, %d levels, %d reached (%.1f%%); %s" % (len(lv), n, r, 100.0 * r / max(n, 1), levels.counts))
