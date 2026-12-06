"""Which of a map's surfaces a walk from where players arrive gets to: the tiles joined, then one search.

    python tools/nav/reach.py <map id> [--sub N]     joins the built tiles (build.py), prints the counts,
                                                     writes <map>-<sub>/joined.npz beside them

    joined(map id, sub) -> ({(tx, ty): {"cell", "z", "kind", "comp", "reach", "walks", "falls"}}, {"drops", "reach"})
        each tile's surfaces (surfaces.py: a cell's nodes joined inside the cell), sorted by cell then height:
        "comp" is the map's component, "reach" how a walk from a fixed place (places.py) gets there: WALK (2) its
        component holds a fixed place, so every step there can be walked back; DROP (1) only through a fall of
        at most surfaces.DROP, one way; 0 not at all; "walks" and "falls", its cell steps (steps()). The map's
        own: "drops" (n, 2), each a component a fall leaves and the one it lands in; "reach" per component.

Each tile was worked out with a margin of its neighbours' samples (surfaces.build), so its walk
components and drops already hold the steps over its edge: tiles join where a margin's node is the
neighbour's own node of that sample, into the map's components; drops are one-way edges between them;
the search is breadth first from the fixed places' components.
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
WALK, DROP = 2, 1


def folder(map_id, sub, version=None):
    version = version or casc.Storage().version
    return os.path.join(casc.HOME, version, "%d-%d" % (map_id, sub))


def band(t, sub=surfaces.SUB):
    """A tile's band made searchable by sample and height: (its samples, the keys of its nodes sorted, the rows of
    t["band"] in that order). A key is the rank of the node's sample among the band's and its height, so a
    height keeps a thousandth of a millimetre where a key of the sample's own number would round it to 1/16 yd."""
    b = t["band"]
    sample = b[:, 0].astype(np.int64) * (128 * sub) + b[:, 1].astype(np.int64)
    samples = np.unique(sample)
    key = np.searchsorted(samples, sample) * K + b[:, 2] + ZOFF
    order = np.argsort(key, kind="stable")
    return samples, key[order], order


def match(bnd, i, j, z, sub=surfaces.SUB):
    """The row of the band's node at each sample (i, j: integers in the band tile's frame) and height z (to
    SAME), -1 where it holds none."""
    samples, keys, order = bnd
    got = np.full(len(z), -1, np.int64)
    if not len(keys):
        return got
    sample = np.asarray(i, np.int64) * (128 * sub) + np.asarray(j, np.int64)
    rank = np.minimum(np.searchsorted(samples, sample), len(samples) - 1)
    there = samples[rank] == sample
    want = rank * K + z + ZOFF
    at = np.searchsorted(keys, want)
    for off in (-1, 0):
        k = np.clip(at + off, 0, len(keys) - 1)
        ok = there & (np.abs(keys[k] - want) <= SAME) & (got < 0)
        got[ok] = order[k[ok]]
    return got


def steps(tiles, bands, sub=surfaces.SUB):
    """Each tile's cell steps as the packs keep them, and how many over an edge lead off the maps (to a tile
    the map has none of). "walks" (n, 3): a surface, its way (0 along +u, 1 along +v) and the surface stepped
    to as its ordinal among its cell's; "falls" (n, 4): a surface, its way (0 +u, 1 +v, 2 -u, 3 -v), the
    cells along it (0: in its own cell) and the ordinal of the surface landed on. One that ends over the
    tile's edge ends at a margin node (surfaces.build), which is the neighbour's own node of that sample, so
    its surface is the neighbour's; a neighbour that holds no such node is a fault of the build, raised."""
    S = 128 * sub
    cells, first = {}, {}
    for key, t in tiles.items():
        cells[key] = t["cell"].astype(np.int64)
        first[key] = np.searchsorted(cells[key], np.arange(16385))
    out, lost = {}, 0
    for (tx, ty), t in tiles.items():
        mine = cells[tx, ty]
        got = {}
        for name, inner, over in (("walks", t["walk_in"], t["walk_over"]), ("falls", t["drop_in"], t["drop_over"])):
            a, b = inner[:, 0].astype(np.int64), inner[:, 1].astype(np.int64)
            parts = [(a, mine[b] // 128 - mine[a] // 128, mine[b] % 128 - mine[a] % 128, b - first[tx, ty][mine[b]])]
            a = over[:, 0].astype(np.int64)
            du, dv = np.floor_divide(over[:, 1], S).astype(np.int64), np.floor_divide(over[:, 2], S).astype(np.int64)
            for p in (-1, 0, 1):
                for q in (-1, 0, 1):
                    sel = np.flatnonzero((du == p) & (dv == q))
                    other = (tx - q, ty - p)
                    if not len(sel):
                        continue
                    if other not in tiles:
                        lost += len(sel)
                        continue
                    row = match(bands[other], over[sel, 1] - p * S, over[sel, 2] - q * S, over[sel, 3], sub)
                    if (row < 0).any():
                        raise ValueError("tile %s: a %s step over its edge to a node tile %s does not hold" % ((tx, ty), name, other))
                    s = tiles[other]["band"][row, 4].astype(np.int64)
                    there = cells[other][s]
                    parts.append((a[sel], np.floor_divide(over[sel, 1], sub).astype(np.int64) - mine[a[sel]] // 128,
                                  np.floor_divide(over[sel, 2], sub).astype(np.int64) - mine[a[sel]] % 128, s - first[other][there]))
            a, dI, dJ, ordinal = (np.concatenate(v) for v in zip(*parts))
            if ((dI != 0) & (dJ != 0)).any() or (name == "walks" and (np.abs(dI) + np.abs(dJ) != 1).any()):
                raise ValueError("a %s step not along one way" % name)
            way = np.where(dI > 0, 0, np.where(dJ > 0, 1, np.where(dI < 0, 2, np.where(dJ < 0, 3, 0))))
            rows = np.stack([a, way, np.abs(dI) + np.abs(dJ), ordinal], 1)
            rows = np.unique(rows, axis=0) if len(rows) else np.zeros((0, 4), np.int64)
            got[name] = (rows[:, [0, 1, 3]] if name == "walks" else rows).astype(np.int32)
        out[tx, ty] = got
    return out, lost


def solve(tiles, trace=None, sub=surfaces.SUB):
    """tiles: {(tx, ty): a tile's result}. -> what joined() gives, and the counts."""
    S = 128 * sub
    base, total = {}, 0
    for key in sorted(tiles):
        base[key] = total
        total += int(tiles[key]["comps"][0])
    bands = {key: band(t, sub) for key, t in tiles.items()}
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
                row = match(bands[other], m[sel, 0] - a * S, m[sel, 1] - b * S, m[sel, 2], sub)
                ok = row >= 0
                shared += len(sel)
                matched += int(ok.sum())
                wa.append(m[sel[ok], 3].astype(np.int64) + base[tx, ty])
                wb.append(tiles[other]["band"][row[ok], 3].astype(np.int64) + base[other])
    wa, wb, da, db = (np.concatenate(v) if v else np.zeros(0, np.int64) for v in (wa, wb, da, db))
    n, label = connected_components(coo_matrix((np.ones(len(wa), np.int8), (wa, wb)), shape=(total, total)), directed=False)
    seeds = np.unique(np.concatenate([label[t["seeds"] + base[k]] for k, t in tiles.items()] + [np.zeros(0, np.int64)]).astype(np.int64))
    edges = np.unique(np.stack([label[da], label[db]], 1), axis=0) if len(da) else np.zeros((0, 2), np.int64)
    edges = edges[edges[:, 0] != edges[:, 1]]
    # one more node, the start, with an edge to every seed
    src = np.concatenate([edges[:, 0], np.full(len(seeds), n)])
    dst = np.concatenate([edges[:, 1], seeds])
    graph = coo_matrix((np.ones(len(src), np.int8), (src, dst)), shape=(n + 1, n + 1)).tocsr()
    order, before = breadth_first_order(graph, n, directed=True, return_predecessors=True)
    how = np.zeros(n + 1, np.uint8)
    how[order] = DROP
    how[seeds] = WALK
    how = how[:n]
    if trace is not None:
        trace.update(base=base, label=label, before=before, start=n, drops=(da, db), walks=(wa, wb))
    mask, lost = steps(tiles, bands, sub)
    out = {}
    for key, t in tiles.items():
        comp = label[base[key] + t["comp"]]
        out[key] = {"cell": t["cell"], "z": t["z"], "kind": t["kind"], "comp": comp.astype(np.int32), "reach": how[comp], **mask[key]}
    counts = {"tile components": total, "map components": n, "with a fixed place": len(seeds), "reached": int((how > 0).sum()),
              "drops": len(edges), "margin nodes": shared, "of them the neighbour's own": matched,
              "steps off the maps": lost}
    return out, {"drops": edges.astype(np.int32), "reach": how}, counts


def load_tiles(map_id, sub):
    f = folder(map_id, sub)
    tiles = {}
    for name in os.listdir(f):
        parts = name[:-4].split("_")
        if name.endswith(".npz") and len(parts) == 2 and parts[0].isdigit():
            with np.load(os.path.join(f, name)) as z:
                tiles[int(parts[0]), int(parts[1])] = {k: z[k] for k in z.files}
    return tiles


def joined(map_id, sub=surfaces.SUB, fresh=False):
    path = os.path.join(folder(map_id, sub), "joined.npz")
    if fresh or not os.path.exists(path):
        out, whole, counts = solve(load_tiles(map_id, sub), sub=sub)
        flat = {"map_" + k: v for k, v in whole.items()}
        for (tx, ty), t in out.items():
            for k, v in t.items():
                flat["%d_%d_%s" % (tx, ty, k)] = v
        np.savez_compressed(path + ".part.npz", **flat)
        os.replace(path + ".part.npz", path)
        joined.counts = counts
    out, whole = {}, {}
    with np.load(path) as z:
        for name in z.files:
            if name.startswith("map_"):
                whole[name[4:]] = z[name]
            else:
                tx, ty, k = name.split("_")
                out.setdefault((int(tx), int(ty)), {})[k] = z[name]
    return out, whole


if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    sub = int(sys.argv[sys.argv.index("--sub") + 1]) if "--sub" in sys.argv else surfaces.SUB
    if "--sub" in sys.argv:
        args.remove(str(sub))
    lv, whole = joined(int(args[0]), sub, fresh=True)
    n = sum(len(t["cell"]) for t in lv.values())
    walk = sum(int((t["reach"] == WALK).sum()) for t in lv.values())
    drop = sum(int((t["reach"] == DROP).sum()) for t in lv.values())
    print("%d tiles, %d surfaces: %d (%.1f%%) walked to from a fixed place, %d more (%.1f%%) only by a drop; %s" % (
        len(lv), n, walk, 100.0 * walk / max(n, 1), drop, 100.0 * drop / max(n, 1), joined.counts))
