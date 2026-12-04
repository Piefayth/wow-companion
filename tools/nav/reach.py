"""Which of a map's surfaces a walk from where players arrive gets to: the tiles joined, then one search.

    python tools/nav/reach.py <map id> [--sub N]     joins the built tiles (build.py), prints the counts,
                                                     writes <map>-<sub>/levels.npz beside them

    levels(map id, sub) -> {(tx, ty): {"cell", "z", "zmin", "zmax", "kind", "reached"}}: each tile's
        levels (surfaces.py: a cell's surfaces, sorted by cell then height), reached True where a walk
        from a seed (places.py) gets to one of the level's nodes, dropping at most surfaces.DROP.

A tile's walk components are joined to its neighbours' along their shared side by the same step rule
as inside a tile (surfaces.py, with the far side's links the tile kept), into the map's components;
drops are one-way edges between them; the search is breadth first from the seeds' components.
"""
import os
import sys

import numpy as np
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import breadth_first_order, connected_components

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import casc  # noqa: E402
import surfaces  # noqa: E402
from surfaces import DROP, HEIGHT, CLEAR, K, STEP, ZOFF  # noqa: E402


def folder(map_id, sub, version=None):
    version = version or casc.Storage().version
    return os.path.join(casc.HOME, version, "%d-%d" % (map_id, sub))


def _join(a, b, far):
    """Steps between side nodes a and b (pos, z, comp) across links far (pos, lo, hi): (walks, drops) as comp pairs,
    a's comps first in walks; drops (from, to, whether from is a's)."""
    if not len(a) or not len(b):
        return np.zeros((0, 2), np.int64), np.zeros((0, 3), np.int64)
    blockers = surfaces._merge(far[:, 0].astype(np.int64), far[:, 1], far[:, 2])
    walks, drops = [], []
    for first, second, mine in ((a, b, 1), (b, a, 0)):
        key = second[:, 0] * K + second[:, 1] + ZOFF
        order = np.argsort(key, kind="stable")
        second, key = second[order], key[order]
        at = np.searchsorted(key, first[:, 0] * K + first[:, 1] + ZOFF)
        link = first[:, 0].astype(np.int64)
        for off in (-1, 0):
            j = at + off
            ok = (j >= 0) & (j < len(second))
            j = np.clip(j, 0, len(second) - 1)
            ok &= second[j, 0] == first[:, 0]
            dz = second[j, 1] - first[:, 1]
            top = np.maximum(second[j, 1], first[:, 1])
            if mine:
                step = ok & (np.abs(dz) <= STEP)
                step[step] = ~surfaces._blocked(blockers, link[step], top[step] + CLEAR, top[step] + HEIGHT)
                walks.append(np.stack([first[step, 2], second[j[step], 2]], 1))
            if off == -1:
                fall = ok & (dz < -STEP) & (dz >= -DROP)
                fall[fall] = ~surfaces._blocked(blockers, link[fall], first[fall, 1] + CLEAR, first[fall, 1] + HEIGHT)
                drops.append(np.stack([first[fall, 2], second[j[fall], 2], np.full(fall.sum(), mine)], 1))
    return np.concatenate(walks).astype(np.int64), np.concatenate(drops).astype(np.int64)


def solve(tiles):
    """tiles: {(tx, ty): a tile's result}. -> {(tx, ty): reached (bool per level)}, counts."""
    base, total = {}, 0
    for key in sorted(tiles):
        base[key] = total
        total += int(tiles[key]["comps"][0])
    wa, wb, da, db = [], [], [], []
    for (tx, ty), t in tiles.items():
        da.append(t["drops"][:, 0] + base[tx, ty])
        db.append(t["drops"][:, 1] + base[tx, ty])
        for other, mine, theirs, far in (((tx, ty - 1), "side_u1", "side_u0", "far_u"), ((tx - 1, ty), "side_v1", "side_v0", "far_v")):
            o = tiles.get(other)
            if o is None:
                continue
            walks, drops = _join(t[mine], o[theirs], t[far])
            wa.append(walks[:, 0] + base[tx, ty])
            wb.append(walks[:, 1] + base[other])
            from_mine = drops[:, 2] == 1
            da.append(np.where(from_mine, drops[:, 0] + base[tx, ty], drops[:, 0] + base[other]))
            db.append(np.where(from_mine, drops[:, 1] + base[other], drops[:, 1] + base[tx, ty]))
    wa, wb, da, db = (np.concatenate(v) if v else np.zeros(0, np.int64) for v in (wa, wb, da, db))
    n, label = connected_components(coo_matrix((np.ones(len(wa), np.int8), (wa, wb)), shape=(total, total)), directed=False)
    seeds = np.unique(np.concatenate([label[t["seeds"] + base[k]] for k, t in tiles.items()] + [np.zeros(0, np.int64)]).astype(np.int64))
    # one more node, the start, with an edge to every seed
    src = np.concatenate([label[da], np.full(len(seeds), n)])
    dst = np.concatenate([label[db], seeds])
    graph = coo_matrix((np.ones(len(src), np.int8), (src, dst)), shape=(n + 1, n + 1)).tocsr()
    order = breadth_first_order(graph, n, directed=True, return_predecessors=False)
    got = np.zeros(n + 1, bool)
    got[order] = True
    out = {}
    for key, t in tiles.items():
        comp_reached = got[label[base[key]:base[key] + int(t["comps"][0])]]
        reached = np.zeros(len(t["cell"]), bool)
        pairs = t["level_comp"]
        reached[pairs[comp_reached[pairs[:, 1]], 0]] = True
        out[key] = reached
    return out, {"tile components": total, "map components": n, "seed components": len(seeds), "reached components": int(got.sum()) - 1}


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
        reached, counts = solve(tiles)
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
