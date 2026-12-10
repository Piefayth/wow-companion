"""Tests for our walking maps' rules (tools/nav/surfaces.py, reach.py) on tiles made here.

    python tools/guard.py tools/test_walkmaps.py        (needs numpy, scipy and lupa: the developers' Python, not -I)

Each case builds a tile by hand (flat or sloped terrain, a hole, water, model triangles) and holds:
  1. flat ground: every cell one surface at the ground's height, the whole tile one component, each
     cell stepping to the next along u and along v
  2. the slope limit: ground at 45 degrees is walked, at 55 it is not, and the top of a 55 degree
     bank only drops to its foot (one way) when the bank is no higher than a fall may be
  3. a hole in the terrain is no ground
  4. a wall no sample sees (a vertical sheet) parts the ground; a door in it joins it again, and the
     steps through it are the door's; a wall through the middle of cells makes each two surfaces
  5. a floor over the ground is a second surface, stepping only to the floor, dropping to the ground at its
     edges; a ceiling lower than a body takes the ground under it;
     a floor's underside (a triangle facing down) is no floor
  6. water deeper than a swim is a water surface, shallow water is ground, the sea
     the game tires you in is nothing
  7. a sample's place: a tile's cell (I, J) is the ground at x0 + I cells, y0 + J cells (the corner
     Travel's T.GroundRead counts from), with the tile's rows read from the north-west
  8. two tiles side by side are one walk (the samples they share are the same nodes in both); reach
     from a fixed place gets everything joined to it (walked to), and what a drop leads to, over a
     tile's edge too (by a drop only), and nothing behind a wall or up a cliff; the cell steps over an
     edge, a walk along u and along v and a drop, each kept once, by the tile it leaves; a step off the
     maps (a model past an edge where the map has no tile) counted
  every build: its surfaces, their samples and steps worked out again from its own sample steps (derived), and
     the steps reach.py keeps read back as the format says, node by node, to the builds' (kept); a cliff and a
     60 degree bank drop one way, over cells
  10. liquids: magma and slime are no ground at any depth and no surface; a building's pool is liquid down to
     its group's floor; a layer of water deep under another is in it; a fall into water lands on the water,
     into magma there is none, and none goes on along a liquid's bed; the readers of the client's bytes (a
     group's MLIQ, a chunk's MH2O layers) on bytes made here
  11. the body between two samples: a wall higher than a jump over the lower foot is no step though it is
     little over the higher; a fence a jump clears is stepped over, one higher is not, nor a gap lower than
     a body; off an edge by a jump over a parapet no higher than one, and no jump while sliding down a bank;
     a swimmer's feet are a swim under the water: a deck over water is stepped onto from a shelf waded beside
     it, at both its ends alike, never by a swimmer from beside or beneath unless a jump from those feet, and
     the water under it is swum where a swimmer's head has room; a cell whose walk passes over itself holds
     two surfaces that step to each other inside it
  9. the packed data addon (tools/nav/pack.py) read back by the Compendium's Sources.lua, through Travel's Walk.lua, under
     Lua 5.1 (needs lupa):
     each cell's kind, spread and floors, whole and in slices; reach from the fixed places and the player's points,
     their tile read in slices;
     the samples, steps and drops unpacked (unpack_tile) to what was packed; on the shipped maps, tiles at random
     read the same, whole and in slices, with no reach and the fixed places' (pack.unpack_tile's surfaces the reference)
"""
import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "nav"))
import reach  # noqa: E402
import surfaces  # noqa: E402
from geometry import TILE, UNIT  # noqa: E402

problems = []


def check(what, ok):
    if not ok:
        problems.append(what)


class Flat:
    """A tile whose ground is height(x, y) at each terrain vertex, x and y the world's; x0, y0 its least."""

    def __init__(self, height=lambda x, y: 0.0, x0=0.0, y0=0.0):
        self.heights = np.zeros((16, 16, 145), np.float32)
        self.base = np.zeros((16, 16, 3), np.float32)
        self.holes = np.zeros((128, 128), bool)
        self.has = np.ones((16, 16), bool)
        self.liquids = np.zeros((0, 4), np.float32)
        self.triangles = np.zeros((0, 3, 3), np.float32)
        self.pools = (np.zeros((0, 3, 3), np.float32), np.zeros(0, np.uint8), np.zeros(0, np.float32))
        for cy in range(16):
            for cx in range(16):
                for r in range(9):
                    for c in range(9):
                        self.heights[cy, cx, r * 17 + c] = height(x0 + TILE - (cy * 8 + r) * UNIT, y0 + TILE - (cx * 8 + c) * UNIT)
                for r in range(8):
                    for c in range(8):
                        self.heights[cy, cx, r * 17 + 9 + c] = height(x0 + TILE - (cy * 8 + r + 0.5) * UNIT, y0 + TILE - (cx * 8 + c + 0.5) * UNIT)

    def water(self, z, kind=1, rows=slice(0, 128)):
        """A layer of liquid over the tile's quads of rows (from the north), every column."""
        r, c = np.meshgrid(np.arange(128)[rows], np.arange(128), indexing="ij")
        layer = np.stack([r.ravel(), c.ravel(), np.full(r.size, z), np.full(r.size, kind)], 1).astype(np.float32)
        self.liquids = np.concatenate([self.liquids, layer])
        return self

    def quad(self, a, b, c, d):
        """Two triangles on four world points."""
        t = np.array([[a, b, c], [a, c, d]], np.float32)
        self.triangles = np.concatenate([self.triangles, t])
        return self

    def pool(self, a, b, c, d, kind=1, floor=-1e9):
        """A building's liquid on four world points, its group's box down to floor."""
        t = np.array([[a, b, c], [a, c, d]], np.float32)
        self.pools = (np.concatenate([self.pools[0], t]), np.concatenate([self.pools[1], np.full(2, kind, np.uint8)]),
                      np.concatenate([self.pools[2], np.full(2, floor, np.float32)]))
        return self


def build(tile, x0=0.0, y0=0.0, around=None, seeds=(), debug=None):
    """around: {(du, dv): the neighbour du tiles north and dv west}. Every build's surfaces and steps are held to
    its sample steps (derived)."""
    tiles = dict(around or {})
    tiles[0, 0] = tile
    grid = {(du, dv): surfaces.quads(tiles[du, dv]) if (du, dv) in tiles else None for du in (-1, 0, 1) for dv in (-1, 0, 1)}
    tris = np.concatenate([n.triangles for n in tiles.values()])
    pools = tuple(np.concatenate([n.pools[k] for n in tiles.values()]) for k in range(3))
    debug = {} if debug is None else debug
    out = surfaces.build(surfaces.widen(grid), tris, pools, x0, y0, seeds=seeds, debug=debug)
    derived(out, debug)
    return out


def bits_of(n, row, bit):
    """for each of n rows, its bits (0..15) set: the OR of 1 << bit over the row's entries"""
    t = np.zeros((n, 16), np.int64)
    t[row, bit] = 1
    return t @ (1 << np.arange(16, dtype=np.int64))


def derived(out, d):
    """The surfaces and their steps held to the samples' own, worked out again here: a cell's nodes joined by
    steps inside the cell are a piece; a node's turn is how many of its piece lie under it at its sample; a
    surface is a piece's nodes of one turn joined by those steps. So each of the tile's nodes is on one, none
    holds a sample twice, each is one piece of its own steps, its numbers are its nodes'; its own steps are
    the bits kept, the other steps between two of the tile's surfaces a row a way with a bit a sample left,
    every drop between two surfaces a row, a step or drop to a margin node a row ending at that node's sample
    and height."""
    from scipy.sparse import coo_matrix
    from scipy.sparse.csgraph import connected_components
    E, M, sub = d["S"], surfaces.PAD * surfaces.SUB, surfaces.SUB
    oi, oj = d["ns"] // E - M, d["ns"] % E - M
    S = 128 * sub
    own = (oi >= 0) & (oi < S) & (oj >= 0) & (oj < S)
    sf, n, N = d["surface"], len(out["cell"]), len(d["ns"])
    cell = np.where(own, oi // sub * 128 + oj // sub, -1)
    spot = (oi % sub) * sub + oj % sub
    wa, wb = d["wa"], d["wb"]
    parts = lambda sel: connected_components(coo_matrix((np.ones(int(sel.sum())), (wa[sel], wb[sel])), shape=(N, N)), directed=False)[1]
    inside = own[wa] & own[wb] & (cell[wa] == cell[wb])
    piece = parts(inside)
    # (the nodes run by sample, then height: a node's turn is how many nodes before it are of its sample and piece)
    turn = np.zeros(N, np.int64)
    for back in range(1, N):
        under = np.zeros(N, bool)
        under[back:] = own[back:] & own[:-back] & (d["ns"][back:] == d["ns"][:-back])
        if not under.any():
            break
        turn[back:] += under[back:] & (piece[back:] == piece[:-back])
    o = np.flatnonzero(own)
    mine = parts(inside & (turn[wa] == turn[wb]))
    check("surfaces: each node of the tile on one, none in the margin", (sf[o] >= 0).all() and (sf[o] < n).all() and (sf[~own] == -1).all())
    # (one surface a piece and one piece a surface, n of each: each's label the same at every node of the other)
    p_, s_ = mine[o], sf[o]
    to_s, to_p = np.zeros(N, np.int64), np.zeros(int(s_.max(initial=0)) + 1, np.int64)
    named = (s_ >= 0).all()
    if named:
        to_s[p_], to_p[s_] = s_, p_
    check("surfaces: each a piece of its cell's nodes of one turn, joined by the steps between them",
          named and (to_s[p_] == s_).all() and (to_p[s_] == p_).all() and len(np.unique(p_)) == n == len(np.unique(s_)))
    check("surfaces: none holds a sample twice", len(np.unique(sf[o] * (E * E) + d["ns"][o])) == len(o))
    nodes = np.bincount(sf[o], minlength=n)
    zsum = np.bincount(sf[o], weights=d["nz"][o], minlength=n)
    by = np.argsort(sf[o], kind="stable")
    starts = np.searchsorted(sf[o][by], np.arange(n))
    lo, hi = (f.reduceat(d["nz"][o][by], starts) if n else np.zeros(0) for f in (np.minimum, np.maximum))
    ground = np.bincount(sf[o], weights=d["kind"][o] == surfaces.GROUND, minlength=n) > 0
    check("surfaces: each one's cell, nodes, heights, kind and component are its nodes'",
          (out["cell"][sf[o]] == cell[o]).all() and (out["comp"][sf[o]] == d["comp"][o]).all() and (out["nodes"] == nodes).all()
          and np.allclose(out["z"], zsum / np.maximum(nodes, 1), atol=1e-3) and np.allclose(out["zmin"], lo, atol=1e-3)
          and np.allclose(out["zmax"], hi, atol=1e-3) and ((out["kind"] == surfaces.GROUND) == ground).all())
    check("surfaces: sorted by cell then height", (np.diff(out["cell"].astype(np.int64) * 100000 + out["z"]) >= 0).all())
    check("surfaces: the samples each holds", (out["held"] == bits_of(n, sf[o], spot[o])).all())
    along = (d["ns"][wb] - d["ns"][wa] == 1).astype(np.int64)   # 0 along u (the next sample E on), 1 along v
    check("steps: each from a sample to the next along u or v", ((d["ns"][wb] - d["ns"][wa] == E) | (along == 1)).all())
    same = own[wa] & (sf[wa] == sf[wb])
    for w, name in ((0, "along_u"), (1, "along_v")):
        pick = wa[same & (along == w)]
        check("surfaces: each one's own steps %s" % name, (out[name] == bits_of(n, sf[pick], spot[pick])).all())

    fa, fb = d["fa"], d["fb"]
    for what, a, b, more, pick, inner, over in (("step", wa, wb, (along, spot[wa]), own[wa] & ~same, "walk_in", "walk_over"),
                                                ("drop", fa, fb, (d["fw"], spot[fa], d["fd"]), own[fa] & (sf[fa] != sf[fb]), "drop_in", "drop_over")):
        there, past = pick & own[b], pick & ~own[b]
        if what == "step":  # a row a (surface, way, surface), a bit a sample left
            s_, way, k, to = sf[a[there]], along[there], spot[a[there]], sf[b[there]]
            n_ = int(max(s_.max(initial=0), to.max(initial=0))) + 1
            one = np.unique(((s_ * 2 + way) * 16 + k) * n_ + to)
            group, at = np.unique(one // (16 * n_) * n_ + one % n_, return_inverse=True)
            bits = np.bincount(at.ravel(), weights=2.0 ** (one // n_ % 16), minlength=len(group)).astype(np.int64)
            want_in = set(zip((group // n_ // 2).tolist(), (group // n_ % 2).tolist(), (group % n_).tolist(), bits.tolist()))
        else:
            want_in = as_set(np.stack([sf[a[there]]] + [m[there] for m in more] + [sf[b[there]]], 1))
        want_over = as_set(np.stack([sf[a[past]]] + [m[past] for m in more] + [oi[b[past]], oj[b[past]], d["nz"][b[past]]], 1))
        check("steps: each %s between two of the tile's surfaces is a row, and each row is one" % what,
              as_set(out[inner]) == want_in and len(out[inner]) == len(want_in))
        check("steps: each %s over the tile's edge is a row from a node of the tile to a margin node" % what,
              as_set(out[over]) == want_over and len(out[over]) == len(want_over))


WAYS = np.array(((1, 0), (0, 1), (-1, 0), (0, -1)))


def read_nodes(lv, key):
    """A tile's steps and drops (reach.solve's "walks" and "falls") read as the format says, node by node: rows of
    (0 a walk, 1 a fall; the surface left, its sample; the tile ended in (tx, ty), the surface there, its
    sample). A surface is a row of its tile; +u is north past the tile's edge (ty - 1), +v west (tx - 1). A walk
    of way 0 or 1 ends in the next cell, of way 2 or 3 in its own; the ordinal is within the cell ended in."""
    t = lv[key]
    cell = t["cell"].astype(np.int64)
    w = t["walks"].astype(np.int64)
    r, spot = np.nonzero((w[:, 3][:, None] >> np.arange(16)) & 1)
    w = w[r]
    f = t["falls"].astype(np.int64)
    kind = np.concatenate([np.zeros(len(w), np.int64), np.ones(len(f), np.int64)])
    a = np.concatenate([w[:, 0], f[:, 0]])
    spot = np.concatenate([spot, f[:, 2]])
    step = np.concatenate([WAYS[w[:, 1] % 2], WAYS[f[:, 1]] * f[:, 3][:, None]])
    ordinal = np.concatenate([w[:, 2], f[:, 4]])
    i = cell[a] // 128 * 4 + spot // 4 + step[:, 0]
    j = cell[a] % 128 * 4 + spot % 4 + step[:, 1]
    tx, ty = key[0] - j // 512, key[1] - i // 512
    to_cell = (i % 512 // 4) * 128 + j % 512 // 4
    other = (tx != key[0]) | (ty != key[1]) | (to_cell != cell[a])
    check("steps: a walk into the next cell ends there, one inside its cell in it", (other[:len(w)] == (w[:, 1] < 2)).all())
    to = np.zeros(len(a), np.int64)
    for there in set(zip(tx.tolist(), ty.tolist())):
        sel = (tx == there[0]) & (ty == there[1])
        if there not in lv:
            check("steps: none kept to a tile the map has none of", False)
            continue
        first, end = (np.searchsorted(lv[there]["cell"], to_cell[sel] + e) for e in (0, 1))
        to[sel] = first + ordinal[sel]
        ok = to[sel] < end
        check("steps: an ordinal within its cell", ok.all())
        check("steps: the surface ended on holds the sample ended at",
              ok.all() and ((lv[there]["held"][to[sel]].astype(np.int64) >> ((i[sel] % 4) * 4 + j[sel] % 4)) & 1).all())
    check("steps: the surface left holds the sample left", ((t["held"][a].astype(np.int64) >> spot) & 1).all())
    return np.stack([kind, a, spot, tx, ty, to, (i % 4) * 4 + j % 4], 1)


def read_steps(lv, key):
    """A tile's steps and drops between surfaces, each once: (kind, (tile, row), (tile, row))."""
    rows = sorted(set(map(tuple, read_nodes(lv, key)[:, [0, 1, 3, 4, 5]].tolist())))
    return [("fall" if k else "walk", (key, a), ((x, y), b)) for k, a, x, y, b in rows]


def surfaces_at(out, I, J):
    a, b = np.searchsorted(out["cell"], [I * 128 + J, I * 128 + J + 1])
    return [(float(out["z"][k]), int(out["kind"][k])) for k in range(a, b)]


def comps_at(out, I, J):
    a, b = np.searchsorted(out["cell"], [I * 128 + J, I * 128 + J + 1])
    return {int(c) for c in out["comp"][a:b]}


def as_set(a):
    """a table's rows as a set (to a thousandth)"""
    return set(map(tuple, np.round(a, 3).tolist()))


def landed(k, way, depth=1):
    """the sample (0..15 within its cell) a step or drop from sample k ends at, way u+, v+, u-, v- for depth samples"""
    di, dj = (WAYS[way] * np.asarray(depth)[..., None]).T
    return (k // 4 + di) % 4 * 4 + (k % 4 + dj) % 4


def kept(lv, built):
    """reach.solve's steps read back node by node are the builds' own: within a tile between the same surfaces'
    samples, over an edge to the neighbour's surface of its node at the margin node's sample and height (none
    kept where the map has no tile there)."""
    S = 128 * surfaces.SUB
    keys = list(built)
    # every tile's band nodes by (tile, i, j): their heights and surfaces
    band = [built[key]["band"] for key in keys]
    bt = np.concatenate([np.full(len(b), t, np.int64) for t, b in enumerate(band)])
    b = np.concatenate(band)
    bkey = (bt * S + b[:, 0].astype(np.int64)) * S + b[:, 1].astype(np.int64)
    by = np.argsort(bkey, kind="stable")
    bkey, bz, bs = bkey[by], b[by, 2].astype(np.float64), b[by, 4].astype(np.int64)
    index = {key: t for t, key in enumerate(keys)}
    for key, out in built.items():
        got = as_set(read_nodes(lv, key))
        want = []
        w = out["walk_in"].astype(np.int64)
        r, k = np.nonzero((w[:, 3][:, None] >> np.arange(16)) & 1)
        want.append(np.stack([np.zeros(len(r), np.int64), w[r, 0], k, np.full(len(r), key[0]), np.full(len(r), key[1]), w[r, 2],
                              landed(k, w[r, 1])], 1))
        d = out["drop_in"].astype(np.int64)
        want.append(np.stack([np.ones(len(d), np.int64), d[:, 0], d[:, 2], np.full(len(d), key[0]), np.full(len(d), key[1]), d[:, 4],
                              landed(d[:, 2], d[:, 1], d[:, 3])], 1))
        for kind, over, width in ((0, "walk_over", 3), (1, "drop_over", 4)):
            o = out[over]
            i, j, z = o[:, width], o[:, width + 1], o[:, width + 2]
            tx, ty = key[0] - np.floor_divide(j, S).astype(np.int64), key[1] - np.floor_divide(i, S).astype(np.int64)
            t = np.array([index.get(there, -1) for there in zip(tx.tolist(), ty.tolist())], np.int64)
            q = np.flatnonzero(t >= 0)
            qkey = (t[q] * S + np.mod(i[q], S).astype(np.int64)) * S + np.mod(j[q], S).astype(np.int64)
            lo, hi = np.searchsorted(bkey, qkey, "left"), np.searchsorted(bkey, qkey, "right")
            row = np.repeat(np.arange(len(q)), hi - lo)
            at = lo[row] + np.arange(len(row)) - np.repeat(np.cumsum(hi - lo) - (hi - lo), hi - lo)
            match = np.abs(bz[at] - z[q][row]) < 0.02
            check("steps: a margin node is one node of its tile's band", (np.bincount(row[match], minlength=len(q)) == 1).all())
            row, at = q[row[match]], at[match]
            want.append(np.stack([np.full(len(row), kind), o[row, 0].astype(np.int64), o[row, 2].astype(np.int64), tx[row], ty[row], bs[at],
                                  i[row].astype(np.int64) % 4 * 4 + j[row].astype(np.int64) % 4], 1))
        check("steps: those kept for a tile are the build's, node by node", got == as_set(np.concatenate(want)))


def steps_of(out):
    """A tile alone, solved: its surfaces and its cell steps as read_steps reads them."""
    lv = reach.solve({(5, 5): out})[0]
    kept(lv, {(5, 5): out})
    return lv[5, 5], read_steps(lv, (5, 5))


def ground_says(cell, z, kind, reached, s, spread, floors):
    """Whether Ground's answer (s, spread, floors) says of each cell what its surfaces (cell, z, kind, sorted by cell)
    do, counting the reached ones: its kind (1 ground, 2 water only, 3 none reached, 0 none), the yards between its
    highest and lowest, and its floors' heights where more than one (a floor where one is over 2 yd above the last)."""
    s, spread = s.encode("latin-1"), spread.encode("latin-1")
    if len(s) != 16384 or len(spread) != 16384:
        return False
    cell, z, kind = np.asarray(cell, np.int64), np.asarray(z).astype(np.float64), np.asarray(kind)
    reached = np.asarray(reached, bool)
    v = np.zeros(16384, np.int64)
    v[cell] = 3
    kc, kz = cell[reached], z[reached]
    v[kc] = 2
    v[kc[kind[reached] == 1]] = 1
    first = np.concatenate([[True], kc[1:] != kc[:-1]]) if len(kc) else np.zeros(0, bool)
    last = np.concatenate([first[1:], [True]]) if len(kc) else first
    sp = np.zeros(16384, np.int64)
    sp[kc[first]] = np.minimum(255, (kz[last] - kz[first]).astype(np.int64))
    floor = first | np.concatenate([[False], kz[1:] - kz[:-1] > 2]) if len(kc) else first
    floors_in = np.bincount(kc[floor], minlength=16384)
    many = floor & (floors_in[kc] > 1)
    want = {}
    for c, h in zip(kc[many].tolist(), kz[many].tolist()):
        want.setdefault(c, []).append(h)
    got = {int(c) - 1: [fl[i] for i in range(1, len(fl) + 1)] for c, fl in floors.items() if fl and len(fl)}
    return (np.frombuffer(s, np.uint8) == v).all() and (np.frombuffer(spread, np.uint8) == sp).all() and got == want


def packed():
    """9: what pack.py writes, Travel's Walk.lua loads and the Compendium's Sources.lua reads under Lua 5.1: random tiles' surfaces
    come back as Ground's cells (kind, spread, floors), whole and in slices; reach is the fixed places'
    components and, from the player's points, the floor each stands on and what its drops lead to."""
    import base64
    import random
    import zlib
    import luagame
    import pack
    rnd = random.Random(7)
    # components 0..5: 0 holds a fixed place, 1 is dropped to from 0, 2 from 1; 3 and 4 nothing reaches, 3 drops to 4
    whole = {"reach": np.array([2, 1, 1, 0, 0, 0], np.uint8), "drops": np.array([[0, 1], [1, 2], [3, 4]], np.int32)}
    lv = {}
    for key in ((3, 7), (4, 7)):
        cells, zs, kinds, comps = [], [], [], []
        for cell in range(16384):
            z = rnd.uniform(-500, 2000)
            for _ in range(rnd.choice((0, 1, 1, 1, 2, 3))):
                cells.append(cell)
                zs.append(round(z * 4) / 4)
                kinds.append(rnd.choice((1, 1, 2)))
                comps.append(rnd.randrange(6))
                z += rnd.choice((0.5, 3, 40))
        comps = np.array(comps, np.int32)
        n = len(cells)
        held = np.array([rnd.randrange(1, 65536) for _ in range(n)], np.uint16)
        along = [np.array([rnd.randrange(65536) for _ in range(n)], np.int64) & pack._both(held, w) for w in (0, 1)]
        # a step's samples: on the cell's far edge along its way into the next cell, short of it inside the cell
        bits = {0: 0xF000, 1: 0x8888, 2: 0x0FFF, 3: 0x7777}
        walks = {}
        for _ in range(n):
            way = rnd.randrange(4)
            walks[rnd.randrange(n), way, rnd.choice((0, 0, 0, 1, 2))] = rnd.randrange(1, 65536) & bits[way] or bits[way]
        walks = np.array(sorted(k + (v,) for k, v in walks.items()))
        falls = np.unique([(rnd.randrange(n), rnd.randrange(4), rnd.randrange(16), rnd.randrange(1, 17), rnd.choice((0, 0, 1))) for _ in range(n // 20)], axis=0)
        lv[key] = {"cell": np.array(cells, np.uint16), "z": np.array(zs, np.float32), "kind": np.array(kinds, np.uint8),
                   "comp": comps, "reach": whole["reach"][comps], "held": held, "along_u": along[0], "along_v": along[1], "walks": walks, "falls": falls}
    tiles, head = pack.pack(lv, whole)
    for key, s in tiles.items():
        cell, z, kind, comp, held, along_u, along_v, walks, falls = pack.unpack_tile(zlib.decompress(base64.b64decode(s)))
        t = lv[key]
        check("pack: a tile unpacks to what went in", (cell == t["cell"]).all() and (z == t["z"]).all() and (kind == t["kind"]).all() and (comp == t["comp"]).all())
        check("pack: a tile's samples and its surfaces' own steps unpack to what went in",
              (held == t["held"]).all() and (along_u == t["along_u"]).all() and (along_v == t["along_v"]).all())
        check("pack: a tile's steps and drops unpack to what went in",
              len(walks) == len(t["walks"]) and len(falls) == len(t["falls"])
              and (np.unique(walks, axis=0) == t["walks"]).all() and (np.unique(falls, axis=0) == t["falls"]).all())
    lua = luagame.runtime(encoding="latin-1")
    wrap = lua.eval("function(f) return function(...) return f(...) end end")
    inflate = wrap(lambda s: zlib.decompress(base64.b64decode(s)).decode("latin-1"))
    lua.execute("InCombatLockdown = function() return false end local t = 0 debugprofilestop = function() t = t + 0.01 return t end")
    addons = pack.sources(9, tiles, head)
    root = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "addon")
    loads = []
    game = lua.table(Inflate=inflate, AddOnExists=wrap(lambda name: name in addons or name == "WowCompanion_Travel"), Fight=wrap(lambda: False))

    def load(name):
        loads.append(name)
        if name == "WowCompanion_Travel":
            lua.execute("WC = WC or {} WC.Travel = {}")
            lua.execute(open(os.path.join(root, "WowCompanion_Travel", "Walk.lua"), encoding="utf-8").read())
            lua.globals().WC.Travel.Game = game
            return True
        for f, body in addons.get(name, ())[1:]:
            lua.execute(body)
        return name in addons
    game.LoadAddOn = wrap(load)
    lua.globals().HarvestChecklist = lua.table(Game=game)
    S = lua.execute(open(os.path.join(root, "Harvest_Checklist", "Sources.lua"), encoding="utf-8").read() + "\nreturn HarvestChecklist.Sources")
    main = addons["WowCompanion_Walk9"][0][1]
    check("pack: the map's addon and its parts load on demand and need Travel",
          "## LoadOnDemand: 1" in main and "## Dependencies: WowCompanion, WowCompanion_Travel\n" in main and len(addons) >= 2
          and all("## Dependencies: WowCompanion, WowCompanion_Travel\n" in files[0][1] for name, files in addons.items()))
    lost = luagame.runtime(encoding="latin-1")
    lost.execute("InCombatLockdown = function() return false end HarvestChecklist = { Game = { AddOnExists = function() return true end, "
                 "LoadAddOn = function() TRIED = (TRIED or 0) + 1 return false end } }")
    S2 = lost.execute(open(os.path.join(root, "Harvest_Checklist", "Sources.lua"), encoding="utf-8").read() + "\nreturn HarvestChecklist.Sources")
    first = S2.Ground(9, 0, 0)
    check("Sources: a Travel that will not load is no walking maps after one try",
          first is True and S2.Ground(9, 0, 0) is None and not S2.HasGround(9) and lost.globals().TRIED == 1)
    check("Sources: maps while Travel waits to be loaded", S.HasGround(9) and S.Ground(9, 0, 0) is True and loads == ["WowCompanion_Travel"])
    check("Sources: maps where they are installed, none elsewhere", S.HasGround(9) and not S.HasGround(8) and S.Ground(8, 0, 0) is None)
    x0, y0 = (31 - 7) * TILE, (31 - 3) * TILE
    mine = lv[3, 7]
    n = len(mine["cell"])
    while S.Ground(9, x0 + 1, y0 + 1) is True:
        pass
    check("Sources: the map's addon and one part loaded, one at a time", loads == ["WowCompanion_Travel", "WowCompanion_Walk9", "WowCompanion_Walk9_1"])
    check("Sources: no tile where none was packed", S.Ground(9, x0 - 1, y0 + 1) is False)

    def at(cell, sk=10):
        return x0 + (cell // 128 + (sk // 4 + 0.5) / 4) * TILE / 128, y0 + (cell % 128 + (sk % 4 + 0.5) / 4) * TILE / 128

    def floors_of(cell):
        a, b = np.searchsorted(mine["cell"], [cell, cell + 1])
        out = []
        for k in range(a, b):
            if out and mine["z"][k] - mine["z"][k - 1] <= 2:
                out[-1].append(k)
            else:
                out.append([k])
        return out

    def held_sample(ks):
        mask = 0xFFFF
        for k in ks:
            mask &= int(mine["held"][k])
        for sk in range(16):
            if (mask >> sk) & 1:
                return sk
        return None

    # a cell of one floor, all of component 3; one of two floors sharing a sample, its top floor all 5
    one, one_sk = next((c, held_sample(floors_of(c)[0])) for c in range(16384)
                       if len(floors_of(c)) == 1 and all(mine["comp"][k] == 3 for k in floors_of(c)[0])
                       and held_sample(floors_of(c)[0]) is not None)
    two, two_sk = next((c, held_sample(floors_of(c)[0] + floors_of(c)[1])) for c in range(16384)
                       if len(floors_of(c)) == 2 and all(mine["comp"][k] == 5 for k in floors_of(c)[1])
                       and all(mine["comp"][k] != 5 for k in floors_of(c)[0])
                       and held_sample(floors_of(c)[0] + floors_of(c)[1]) is not None)
    top = float(mine["z"][floors_of(two)[1][0]])

    def point(cell, z=None, ze=None, sk=None):
        if sk is None:
            sk = one_sk if cell == one else two_sk if cell == two else 10
        x, y = at(cell, sk)
        return lua.table(x=x, y=y, z=z, ze=ze)

    cases = (([], {0, 1, 2}), ([point(one)], {0, 1, 2, 3, 4}), ([point(two)], {0, 1, 2}),
             ([point(two, top + 0.3, 0.5)], {0, 1, 2, 5}), ([point(two, top + 3, 0.5)], {0, 1, 2}),
             ([point(two), point(two, top), point(two, top + 3, 0.5)], {0, 1, 2, 5}))
    # A truncated tile or an impossible first-surface address is unknown, not an empty floor list: the tile's
    # bytes spoilt as they are inflated (the cell's directory entry, its first surface, made 0)
    inflate_orig = game.Inflate
    corrupt = lua.eval("""function(inflate, cell, shape) return function(src)
        local b = inflate(src)
        if not b or #b < 98326 then return b end
        if shape then return b:sub(1, -2) end
        local n = b:byte(1) + b:byte(2) * 256 + b:byte(3) * 65536 + b:byte(4) * 16777216
        local pos = #b - 16 - 16 * n - 81920 + cell + 1
        for _, off in ipairs({0, 16384, 32768}) do local k = pos + off; b = b:sub(1, k - 1) .. string.char(0) .. b:sub(k + 1) end
        return b end end""")
    for shape in (True, False):
        game.Inflate = corrupt(inflate_orig, one, shape)
        broken = S.Reach(9, lua.table_from([point(one)]))
        check("invalid seed directory is not classified", broken.Step(None) is None and broken.Step(None) is None)
    game.Inflate = inflate_orig
    for given, want in cases:
        R = S.Reach(9, lua.table_from(given))
        steps = 0
        while R.Step(0.001) is False:
            steps += 1
        what = "%d points" % len(given) + ("" if not given else " (z %s)" % given[0].z)
        check("Sources: reach from %s is %s" % (what, sorted(want)), {c for c in range(6) if R.got[c] or (c in (0, 1, 2))} == want)
        # Under this forced deadline the tile's inflate yields once, each recorded point once (one point must
        # not cost 32 calls to scan an entire tile), and each component the drops' walk goes through once
        check("Sources: sparse reach slices (%d for %s)" % (steps, what),
              steps == (1 + len(given) if given else 0) + len(want - {0, 1, 2}))
        whole_ = S.Ground(9, x0 + 1, y0 + 1, R)
        sliced, calls = True, 0
        R2 = S.Reach(9, lua.table_from(given))
        while R2.Step(None) is False:
            pass
        while sliced is True:
            sliced = S.Ground(9, x0 + 1, y0 + 1, R2, 0.001)
            calls += 1
        def flat(fl):
            return {int(k): list(v.values()) for k, v in fl.items()}
        check("Sources: Ground in slices is Ground whole", calls > 2 and sliced[:6] == whole_[:6] and flat(sliced[6]) == flat(whole_[6]))
        s, gx0, gy0, cs, C, spread, floors = S.Ground(9, x0 + 1, y0 + 1, R)
        check("Sources: a tile's corner, cell and count", (gx0, gy0, C) == (x0, y0, 128) and abs(cs - TILE / 128) < 1e-9)
        ok = ground_says(mine["cell"], mine["z"], mine["kind"], np.isin(mine["comp"], sorted(want)), s, spread, floors)
        check("Sources: Ground with reach from %s says each cell's kind, spread and floors" % what, ok)

    # Fine-sample reachability (no cross-wall leak inside a 4.17 yd cell) & exact tile-seam agreement (x=0, y=0)
    seam_cells = np.array([0, 0, 1], np.uint16)
    seam_lv = {(31, 31): {
        "cell": seam_cells,
        "z": np.array([10.0, 10.0, 10.0], np.float32),
        "kind": np.array([1, 1, 1], np.uint8),
        "comp": np.array([1, 2, 0], np.int32),
        "reach": np.array([0, 0, 1], np.uint8),
        "held": np.array([0x00FF, 0xFF00, 0xFFFF], np.uint16),  # room A: samples 0..7, room B: samples 8..15
        "along_u": np.array([0, 0, 0], np.int64),
        "along_v": np.array([0, 0, 0], np.int64),
        "walks": np.empty((0, 4), np.int64),
        "falls": np.empty((0, 5), np.int64),
    }}
    seam_whole = {"comps": 3, "reach": np.array([1, 0, 0], np.uint8), "drops": np.empty((0, 2), np.int32)}
    seam_tiles, seam_head = pack.pack(seam_lv, seam_whole)
    seam_addons = pack.sources(11, seam_tiles, seam_head)
    addons.update(seam_addons)
    # Query exact seam (x=0, y=0): half-open tile (31, 31), cell 0, sample 0 (room A only)
    sg = True
    while sg is True:
        sg = S.Ground(11, 0.0, 0.0)
    check("Sources: exact seam (0, 0) lands on tile (31, 31) with x0=0, y0=0",
          isinstance(sg, tuple) and sg[1] == 0.0 and sg[2] == 0.0 and sg[0].encode("latin-1")[0] == 1)
    sr = S.Reach(11, lua.table_from([lua.table(x=0.0, y=0.0, z=10.0, ze=0.5)]))
    while sr.Step(None) is False:
        pass
    check("Sources: fine-sample seeding at (0, 0) seeds room A (comp 1) without leaking across intra-cell wall to room B (comp 2)",
          bool(sr.got[1]) and not bool(sr.got[2]))


def real(each=6):
    """9 on the shipped walking maps (addon/WowCompanion_Walk0, _1 and their parts): tiles at random read by the
    Compendium's Sources.lua through Travel, whole and in slices, with no reach and with the reach from the fixed
    places, held to pack.unpack_tile's surfaces."""
    import base64
    import random
    import re
    import zlib
    import luagame
    import pack
    root = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "addon")
    lua = luagame.runtime(encoding="latin-1")
    wrap = lua.eval("function(f) return function(...) return f(...) end end")
    lua.execute("InCombatLockdown = function() return false end local t = 0 debugprofilestop = function() t = t + 0.01 return t end")
    inflate = lambda s: zlib.decompress(base64.b64decode(s))

    def load(name):
        if name == "WowCompanion_Travel":
            lua.execute("WC = WC or {} WC.Travel = {}")
            lua.execute(open(os.path.join(root, "WowCompanion_Travel", "Walk.lua"), encoding="utf-8").read())
            lua.globals().WC.Travel.Game = game
        else:
            lua.execute(text(name))
        return True

    def text(name):
        return open(os.path.join(root, name, "Tiles.lua" if "_" in name[len("WowCompanion_Walk"):] else "Map.lua"), encoding="utf-8").read()
    game = lua.table(Inflate=wrap(lambda s: inflate(s).decode("latin-1")), Fight=wrap(lambda: False), LoadAddOn=wrap(load),
                     AddOnExists=wrap(lambda name: os.path.isdir(os.path.join(root, name)) or name == "WowCompanion_Travel"))
    lua.globals().HarvestChecklist = lua.table(Game=game)
    S = lua.execute(open(os.path.join(root, "Harvest_Checklist", "Sources.lua"), encoding="utf-8").read() + "\nreturn HarvestChecklist.Sources")
    rnd = random.Random(3)
    for inst in (0, 1):
        head = text("WowCompanion_Walk%d" % inst)
        fixed = np.frombuffer(inflate(re.search(r'reach="([^"]*)"', head).group(1)), np.uint8)
        part = inflate(re.search(r'parts="([^"]*)"', head).group(1))
        # the fixed places' reach twice: the second's reads are read anew (Sources keeps a read by its handle)
        R, R2 = S.Reach(inst, lua.table()), S.Reach(inst, lua.table())
        for r in (R, R2):
            while r.Step(None) is False:   # (the map's addon loaded, its strings inflated: a call each)
                pass
            check("the shipped maps: map %d's reach from its fixed places" % inst, r.Step(None) is True)
        for key in rnd.sample([k for k in range(4096) if part[k]], each):
            src = re.search(r'T\[%d\]="([^"]*)"' % key, text("WowCompanion_Walk%d_%d" % (inst, part[key]))).group(1)
            cell, z, kind, comp = pack.unpack_tile(inflate(src))[:4]
            x0, y0 = (31 - key // 64) * TILE, (31 - key % 64) * TILE
            for reach, reached, ms in ((None, np.ones(len(cell), bool), None), (R, fixed[comp] > 0, None), (R2, fixed[comp] > 0, 0.001)):
                got = True
                while got is True:
                    got = S.Ground(inst, x0 + 1, y0 + 1, reach, ms)
                check("the shipped maps: map %d's tile %d %s%s says each cell's kind, spread and floors"
                      % (inst, key, "with the fixed places' reach" if reach else "", " in slices" if ms else ""),
                      isinstance(got, tuple) and got[1:5] == (x0, y0, TILE / 128, 128) and ground_says(cell, z, kind, reached, got[0], got[5], got[6]))


def main():
    # 1
    out = build(Flat(lambda x, y: 7.0))
    check("flat: a surface in every cell", len(out["cell"]) == 128 * 128 and (out["z"] == 7.0).all())
    check("flat: one component", int(out["comps"][0]) == 1 and len(out["drops"]) == 0)
    t, st = steps_of(out)
    check("flat: each cell steps to the next along u and along v, nothing else",
          len(st) == 2 * 128 * 127 and all(k == "walk" and int(t["cell"][b[1]]) - int(t["cell"][a[1]]) in (1, 128) for k, a, b in st))

    # 2: a bank along x between x = 200 and 200 + run, rising rise
    for degrees, walked in ((45, True), (55, False)):
        rise = 8.0
        run = rise / math.tan(math.radians(degrees))
        out = build(Flat(lambda x, y: min(max((x - 200) / run, 0.0), 1.0) * rise))
        low, high = comps_at(out, 10, 60), comps_at(out, 100, 60)
        check("%d degrees: the two sides %s" % (degrees, "one walk" if walked else "apart"), (low == high) == walked)
        if not walked:
            drops = {(int(a), int(b)) for a, b in out["drops"]}
            reach_down = any((h, l) in drops for h in high for l in low)
            # the bank is under the samples' spacing nowhere: its top drops to its foot only through its own cells
            check("55 degrees: no drop up", not any((l, h) in drops for h in high for l in low))
            check("55 degrees: nothing on the bank itself", not surfaces_at(out, int((200 + run / 2) / UNIT), 60) or run < UNIT)
            check("55 degrees: its top drops to its foot", reach_down)
    # a cliff: 6 yards straight down drops one way
    out = build(Flat(lambda x, y: 6.0 if x > 200.01 else 0.0))
    low, high = comps_at(out, 10, 60), comps_at(out, 100, 60)
    drops = {(int(a), int(b)) for a, b in out["drops"]}
    check("cliff: apart, a drop down, none up", low != high and any((h, l) in drops for h in high for l in low) and not any((l, h) in drops for h in high for l in low))
    t, st = steps_of(out)
    falls = [(a, b) for k, a, b in st if k == "fall"]
    check("cliff: in each column a drop down it, along -u, to the foot; no step joins top and foot",
          {int(t["cell"][a[1]]) % 128 for a, b in falls} == set(range(128))
          and all(t["z"][a[1]] > 5 and t["z"][b[1]] < 1 and t["cell"][b[1]] < t["cell"][a[1]] for a, b in falls)
          and all(abs(float(t["z"][a[1]]) - float(t["z"][b[1]])) < 2 for k, a, b in st if k == "walk"))
    # a 60 degree bank 12 yards high: its top drops over it, two cells and more
    run = 12.0 / math.tan(math.radians(60))
    t, st = steps_of(build(Flat(lambda x, y: min(max((x - 200) / run, 0.0), 1.0) * 12.0)))
    cells_ = lambda a, b: (int(t["cell"][a[1]]) - int(t["cell"][b[1]])) // 128
    falls = [(a, b) for k, a, b in st if k == "fall"]
    check("a 60 degree bank: drops from its top over it to its foot, along -u, two cells and more",
          falls and all(t["z"][a[1]] > 11 and t["z"][b[1]] < 1 for a, b in falls) and max(cells_(a, b) for a, b in falls) >= 2
          and {int(t["cell"][a[1]]) % 128 for a, b in falls} == set(range(128)))
    out = build(Flat(lambda x, y: 30.0 if x > 200.01 else 0.0))
    check("a 30 yard cliff: no drop", len(out["drops"]) == 0)

    # 3 and 7: a hole at the tile's row 3 from the north, column 5 from the west (greatest y)
    t = Flat()
    t.holes[3, 5] = True
    out = build(t)
    check("hole: no ground there, ground beside", surfaces_at(out, 127 - 3, 127 - 5) == [] and len(surfaces_at(out, 127 - 3, 127 - 6)) == 1)
    out = build(Flat(lambda x, y: x * 0.01 + y * 0.0001))
    z = surfaces_at(out, 40, 90)[0][0]
    check("a cell's place: (I, J) is x0 + I cells, y0 + J cells", abs(z - ((40.5 * UNIT) * 0.01 + (90.5 * UNIT) * 0.0001)) < 0.01)

    # 4: a sheet at x = 300.3 from y = 0 to the tile's far side, 5 yards high
    wall = Flat().quad((300.3, -5, 0), (300.3, TILE + 5, 0), (300.3, TILE + 5, 5), (300.3, -5, 5))
    out = build(wall)
    check("wall: the ground parted", comps_at(out, 10, 60) != comps_at(out, 100, 60) and len(surfaces_at(out, 72, 60)) == 1)

    def across(out):
        """the columns J where a step joins the wall's two sides, the cells I = 71 and 72"""
        t, st = steps_of(out)
        pairs = [(int(t["cell"][a[1]]), int(t["cell"][b[1]])) for k, a, b in st]
        check("cell steps: a step joins one component", all(t["comp"][a[1]] == t["comp"][b[1]] for k, a, b in st))
        return {ca % 128 for ca, cb in pairs if {ca // 128, cb // 128} == {71, 72}}
    check("wall: no step through it", across(out) == set())
    door = Flat().quad((300.3, -5, 0), (300.3, 250, 0), (300.3, 250, 5), (300.3, -5, 5)).quad((300.3, 253, 0), (300.3, TILE + 5, 0), (300.3, TILE + 5, 5), (300.3, 253, 5))
    out = build(door)
    check("door: one walk through 3 yards", comps_at(out, 10, 60) == comps_at(out, 100, 60))
    check("door: the steps through the wall are the door's cell's", across(out) == {60})
    # the same wall and door through the middle of the cells I = 72, between their samples: each such cell
    # two surfaces, and none of them a way through the wall but the door's
    door = Flat().quad((302.1, -5, 0), (302.1, 250, 0), (302.1, 250, 5), (302.1, -5, 5)).quad((302.1, 253, 0), (302.1, TILE + 5, 0), (302.1, TILE + 5, 5), (302.1, 253, 5))
    out = build(door)
    t, st = steps_of(out)
    cellof = lambda e: int(t["cell"][e[1]])
    into = {b[1] for k, a, b in st if cellof(a) // 128 == 71 and cellof(b) // 128 == 72}
    onto = {a[1] for k, a, b in st if cellof(a) // 128 == 72 and cellof(b) // 128 == 73}
    check("a wall through cells: two surfaces of one component in each, one floor", len(surfaces_at(out, 72, 10)) == 2 and len(comps_at(out, 72, 10)) == 1)
    check("a wall through cells: no surface of theirs is a way through but the door's", {int(t["cell"][s_]) % 128 for s_ in into & onto} == {60})
    low = Flat().quad((300.3, -5, 0), (300.3, TILE + 5, 0), (300.3, TILE + 5, 0.4), (300.3, -5, 0.4))
    check("a kerb is stepped over", int(build(low)["comps"][0]) == 1)

    # 5
    bridge = Flat().quad((100, 100, 10), (140, 100, 10), (140, 140, 10), (100, 140, 10))
    out = build(bridge)
    got = surfaces_at(out, int(120 / UNIT), int(120 / UNIT))
    check("a floor over the ground: two surfaces at 0 and 10", [round(z) for z, _ in got] == [0, 10])
    t, st = steps_of(out)
    zs = lambda e: float(t["z"][e[1]])
    walks = [(zs(a), zs(b)) for k, a, b in st if k == "walk"]
    falls = [(zs(a), zs(b)) for k, a, b in st if k == "fall"]
    check("a floor over the ground: the floor steps to the floor, the ground to the ground",
          all(abs(a - b) < 1 for a, b in walks) and sum(a > 5 for a, b in walks) >= 2 * 9 * 8)
    check("a floor over the ground: its edges drop to the ground, and nothing back",
          falls and all(round(a) == 10 and round(b) == 0 for a, b in falls))
    ceiling = Flat().quad((100, 100, 1.2), (140, 100, 1.2), (140, 140, 1.2), (100, 140, 1.2))
    got = surfaces_at(build(ceiling), int(120 / UNIT), int(120 / UNIT))
    check("a low ceiling: only its top", [round(z, 1) for z, _ in got] == [1.2])
    # a slab 4 yards thick: its top faces up, its underside down (wound the other way), as a building's are
    slab = bridge.quad((100, 100, 6), (100, 140, 6), (140, 140, 6), (140, 100, 6))
    got = surfaces_at(build(slab), int(120 / UNIT), int(120 / UNIT))
    check("a slab's underside is no floor: surfaces at 0 and 10 only", [round(z) for z, _ in got] == [0, 10])

    # 6
    got = surfaces_at(build(Flat(lambda x, y: -10.0).water(0.0)), 50, 50)
    check("deep water: a water surface", got == [(0.0, surfaces.WATER)])
    got = surfaces_at(build(Flat(lambda x, y: -0.5).water(0.0)), 50, 50)
    check("shallow water: the ground", got == [(-0.5, surfaces.GROUND)])
    got = surfaces_at(build(Flat(lambda x, y: -10.0).water(0.0, 2)), 50, 50)
    check("the tiring sea: nothing", got == [])

    # 8: tile A (tx 5, ty 5), its neighbour to the north (ty 4) with a wall, and one to the west (tx 4) up a cliff
    w = TILE + 100.2
    for cliff, down in ((20.0, False), (12.0, True)):
        ground = lambda x, y: cliff if y > TILE + 0.01 else 0.0
        A, West = Flat(ground), Flat(ground, 0.0, TILE)
        North = Flat(ground, TILE, 0.0).quad((w, -5, 0), (w, TILE + 5, 0), (w, TILE + 5, 5), (w, -5, 5))
        a = build(A, around={(1, 0): North, (0, 1): West}, seeds=() if down else [(50.0, 50.0, 0.0)])
        north = build(North, TILE, 0.0, around={(-1, 0): A})
        west = build(West, 0.0, TILE, around={(0, -1): A}, seeds=[(50.0, TILE + 50.0, cliff)] if down else ())
        out, whole, counts = reach.solve({(5, 5): a, (5, 4): north, (4, 5): west})
        check("every margin node is its neighbour's own", counts["margin nodes"] == counts["of them the neighbour's own"] > 0)
        check("no step off the maps where every neighbour with ground is there", counts["steps off the maps"] == 0)
        kept(out, {(5, 5): a, (5, 4): north, (4, 5): west})
        st = [e for key in out for e in read_steps(out, key)]
        tiles_ = lambda kind, a, b: [(e[1][0], e[2][0]) for e in st if e[0] == kind].count((a, b))
        I = lambda e: int(out[e[0]]["cell"][e[1]]) // 128
        J = lambda e: int(out[e[0]]["cell"][e[1]]) % 128
        north_steps = [(a, b) for k, a, b in st if k == "walk" and a[0] != b[0] and (5, 4) in (a[0], b[0])]
        check("two tiles: each column steps north over the edge, kept once, by the tile south of it, to the same column",
              len(north_steps) == 128 and all(a[0] == (5, 5) and I(a) == 127 and I(b) == 0 and J(a) == J(b) for a, b in north_steps))
        check("two tiles: no step up the %d yard cliff to the west" % cliff, tiles_("walk", (5, 5), (4, 5)) + tiles_("walk", (4, 5), (5, 5)) == 0)
        west_falls = [(a, b) for k, a, b in st if k == "fall" and a[0] != b[0]]
        if down:
            check("two tiles: the cliff to the west drops in every row over the edge, kept by the tile it leaves",
                  {I(a) for a, b in west_falls} == set(range(128)) and all(a[0] == (4, 5) and b[0] == (5, 5) and J(a) == 0 and J(b) >= 124 for a, b in west_falls))
        else:
            check("two tiles: no drop from a 20 yard cliff", not west_falls)
        here, n, up = out[5, 5]["reach"], out[5, 4], out[4, 5]["reach"]
        cells = n["cell"].astype(int)
        if down:
            check("reach: the cliff's top walked to, its foot only by the drop, 12 yards over a tile's edge",
                  (up == reach.WALK).all() and (here == reach.DROP).all() and len(whole["drops"]) == 1)
            check("reach: the neighbour up to its wall, nothing behind", (n["reach"][cells // 128 < 23] == reach.DROP).all() and not n["reach"][cells // 128 > 24].any())
        else:
            check("reach: the seed's tile whole", (here == reach.WALK).all())
            check("reach: the neighbour up to its wall, nothing behind", (n["reach"][cells // 128 < 23] == reach.WALK).all() and not n["reach"][cells // 128 > 24].any())
            check("reach: not up a 20 yard cliff", not up.any())
    # A at 12 yards and the tile west of it the same, the tile north of it 12 lower: a walk over the v edge, a
    # drop over the u edge; and a tile alone whose own model reaches past its edge, where the map has no tile
    high = lambda x, y: 12.0 if x < TILE - 0.01 else 0.0
    # and a deck at 12 yards from A out over the north tile's ground: a second surface there, stepped onto
    A, West = Flat(high), Flat(high, 0.0, TILE)
    North = Flat(high, TILE, 0.0).quad((TILE - 10, 100, 12), (TILE + 20, 100, 12), (TILE + 20, 120, 12), (TILE - 10, 120, 12))
    built = {(5, 5): build(A, around={(1, 0): North, (0, 1): West}), (4, 5): build(West, 0.0, TILE, around={(0, -1): A}),
             (5, 4): build(North, TILE, 0.0, around={(-1, 0): A})}
    out, whole, counts = reach.solve(built)
    kept(out, built)
    st = [e for key in out for e in read_steps(out, key)]
    I = lambda e: int(out[e[0]]["cell"][e[1]]) // 128
    J = lambda e: int(out[e[0]]["cell"][e[1]]) % 128
    west = [(a, b) for k, a, b in st if k == "walk" and {a[0], b[0]} == {(5, 5), (4, 5)}]
    # (the row I = 127 is the bank down to the north tile)
    check("two tiles: each row steps west over the edge, kept by the tile east of it, to the same row",
          sorted(I(a) for a, b in west)[:127] == list(range(127)) and all(a[0] == (5, 5) and J(a) == 127 and J(b) == 0 and I(a) == I(b) for a, b in west))
    north = [(k, a, b) for k, a, b in st if {a[0], b[0]} == {(5, 5), (5, 4)}]
    deck = {J(a) for k, a, b in north if k == "walk"}
    check("two tiles: each column drops north over the edge but the deck's, which step onto it, kept by the tile they leave",
          {J(a) for k, a, b in north} == set(range(128)) and deck and deck <= set(range(23, 30))
          and all(a[0] == (5, 5) and b[0] == (5, 4) and (k == "fall" and I(b) <= 3 or k == "walk" and I(b) == 0 and out[b[0]]["z"][b[1]] > 11)
                  for k, a, b in north))
    # a floor over ground walled in under it, each of its own component, the floor's found first
    box = Flat().quad((100, 100, 10), (140, 100, 10), (140, 140, 10), (100, 140, 10))
    for (x0_, y0_), (x1_, y1_) in (((100.7, 100.7), (139.3, 100.7)), ((139.3, 100.7), (139.3, 139.3)), ((139.3, 139.3), (100.7, 139.3)), ((100.7, 139.3), (100.7, 100.7))):
        box.quad((x0_, y0_, -1), (x1_, y1_, -1), (x1_, y1_, 5), (x0_, y0_, 5))
    out = build(box)
    got = surfaces_at(out, int(120 / UNIT), int(120 / UNIT))
    check("a floor over walled-in ground: two surfaces, the floor of a component before the ground's, sorted by height",
          [round(z) for z, _ in got] == [0, 10] and len(comps_at(out, int(120 / UNIT), int(120 / UNIT))) == 2)
    # four tiles about a corner, each its own ground (their shared lines differ), water in one, and a chunk of the
    # north tile missing beside A: each build of the samples it shares with another the same, both ways round
    def around(tiles, key):
        x0, y0 = tiles[key][1:]
        return {(round((x - x0) / TILE), round((y - y0) / TILE)): t for k, (t, x, y) in tiles.items() if k != key}
    tiles = {(5, 5): (Flat(lambda x, y: 2.0), 0.0, 0.0), (5, 4): (Flat(lambda x, y: 2.3, TILE, 0.0), TILE, 0.0),
             (4, 5): (Flat(lambda x, y: -0.6, 0.0, TILE).water(3.0), 0.0, TILE), (4, 4): (Flat(lambda x, y: 2.9, TILE, TILE), TILE, TILE)}
    north = tiles[5, 4][0]
    north.has[15, 8] = False   # its row nearest A, the chunk at v 56..63: no heights, as the reader leaves one
    north.heights[15, 8] = 0.0
    built = {key: build(t, x0, y0, around=around(tiles, key)) for key, (t, x0, y0) in tiles.items()}
    try:
        out, whole, counts = reach.solve(built)
        kept(out, built)
        same = counts["margin nodes"] == counts["of them the neighbour's own"] > 0
    except ValueError:
        same = False
    S = 128 * surfaces.SUB
    M = surfaces.PAD * surfaces.SUB
    for (ytx, yty), y in built.items():
        for (xtx, xty), x in built.items():
            du, dv = yty - xty, ytx - xtx
            if (du, dv) == (0, 0):
                continue
            m = y["margin"]
            mine = int(((np.floor_divide(m[:, 0], S) == du) & (np.floor_divide(m[:, 1], S) == dv)).sum())
            span = lambda d, a: (a >= 0) & (a < M) if d == 1 else (a >= S - M) & (a < S) if d == -1 else (a >= 0) & (a < S)
            b = x["band"]
            theirs = int((span(du, b[:, 0]) & span(dv, b[:, 1])).sum())
            same &= mine == theirs
    check("four tiles about a corner, their ground, water and a missing chunk differing: each one's margin is its "
          "neighbours' own nodes there, all of them", same)
    a = built[5, 5]
    edge = (a["cell"] // 128 == 127) & (a["cell"] % 128 >= 57) & (a["cell"] % 128 <= 62)
    check("a missing chunk beside a tile gives its edge no heights", edge.any() and np.allclose(a["z"][edge], 2.0, atol=1e-3))
    # a node is matched to its sample's node within SAME of its height, wherever the sample is in the tile
    band_ = {"band": np.array([[511, 3, 1000.0, 0, 0], [511, 3, 1000.5, 0, 1], [0, 0, -500.0, 0, 2], [7, 9, 10.0, 0, 3]])}
    got = reach.match(reach.band(band_), [511, 511, 511, 511, 0, 7, 9], [3, 3, 3, 4, 0, 9, 7],
                      np.array([1000.015, 1000.03, 1000.49, 1000.0, -500.0, 10.0, 10.0]))
    check("match: within SAME of a node of the same sample, not past it, nor another sample's",
          [int(r) for r in got] == [0, -1, 1, -1, 2, 3, -1])
    pier = Flat().quad((TILE - 10, 100, 3), (TILE + 20, 100, 3), (TILE + 20, 110, 3), (TILE - 10, 110, 3))
    out, whole, counts = reach.solve({(5, 5): build(pier)})
    check("a model past the tile's edge where the map has no tile: its steps off the maps counted",
          counts["steps off the maps"] > 0 and not any(b[0] != (5, 5) for k, a, b in read_steps(out, (5, 5))))

    # 10: liquids
    for kind, name in ((3, "magma"), (4, "slime")):
        check("%s: no ground under it however shallow, none on it" % name,
              surfaces_at(build(Flat(lambda x, y: -0.5).water(0.0, kind)), 50, 50) == [] and surfaces_at(build(Flat(lambda x, y: -10.0).water(0.0, kind)), 50, 50) == [])
    check("the tiring sea's shallows are waded", surfaces_at(build(Flat(lambda x, y: -0.5).water(0.0, 2)), 50, 50) == [(-0.5, surfaces.GROUND)])
    at = int(120 / UNIT)
    square = ((100, 100, 0), (140, 100, 0), (140, 140, 0), (100, 140, 0))
    check("a building's pool: water swum over ground deep under it", surfaces_at(build(Flat(lambda x, y: -5.0).pool(*square)), at, at) == [(0.0, surfaces.WATER)]
          and surfaces_at(build(Flat(lambda x, y: -5.0).pool(*square)), 10, 10) == [(-5.0, surfaces.GROUND)])
    check("a building's pool: the ground under its group's floor is not in it",
          surfaces_at(build(Flat(lambda x, y: -5.0).pool(*square, floor=-2.0)), at, at) == [(-5.0, surfaces.GROUND), (0.0, surfaces.WATER)])
    check("a building's pool of magma: nothing in it, the ground under its group's floor stands",
          surfaces_at(build(Flat(lambda x, y: -0.5).pool(*square, kind=3)), at, at) == []
          and surfaces_at(build(Flat(lambda x, y: -5.0).pool(*square, kind=3, floor=-2.0)), at, at) == [(-5.0, surfaces.GROUND)])
    check("two layers of water: one deep under the other is in it, one within a hair of it is the same water",
          surfaces_at(build(Flat(lambda x, y: -10.0).water(0.0).water(-3.0)), 50, 50) == [(0.0, surfaces.WATER)]
          and surfaces_at(build(Flat(lambda x, y: -10.0).water(-0.04).water(0.0)), 50, 50) == [(0.0, surfaces.WATER)])
    # a cliff 6 yards over a bed 3 under a liquid's surface (the quads from x = 191.67 to the cliff, its bank too),
    # dry ground past it within a slide of the cliff's top
    bed = lambda x, y: 6.0 if x > 200.01 else -3.0 if x > 190.0 else -5.0
    rows = [r for r in range(128) if 190.0 < TILE - (r + 0.5) * UNIT < 204.2]
    for kind, name in ((1, "water"), (3, "magma"), (2, "the tiring sea")):
        t, st = steps_of(build(Flat(bed).water(0.0, kind, rows)))
        falls = [(float(t["z"][a[1]]), float(t["z"][b[1]]), int(t["kind"][b[1]])) for k, a, b in st if k == "fall" and t["z"][a[1]] > 5]
        if kind == 1:
            check("a fall into water lands on the water, never past it along its bed", falls and all(b == 0.0 and k == surfaces.WATER for a, b, k in falls))
        else:
            check("a fall into %s: no drop, and none along its bed to the ground past it" % name, not falls)
    # the readers of the client's bytes: a building group's liquid, and a chunk's two layers
    import struct
    import geometry
    mliq = struct.pack("<4I3fH", 3, 2, 2, 1, 10.0, 20.0, 5.0, 0) + b"".join(struct.pack("<If", 0, h) for h in (4.0, 4.0, 9.0, 6.0, 6.0, 9.0)) + bytes([0x00, 0x0F])
    tris, liquid = geometry._pool(mliq, 0, 1344, True)
    check("a group's liquid: two triangles a quad that holds liquid, flat at its corners' mean, from the grid's corner; none for a quad that holds none",
          tris.shape == (2, 3, 3) and np.allclose(tris[:, :, 2], 5.0) and np.allclose(tris[:, :, :2].min((0, 1)), (10.0, 20.0))
          and np.allclose(tris[:, :, :2].max((0, 1)), (10.0 + UNIT, 20.0 + UNIT)) and liquid == 1344)
    check("a group's liquid: the first buildings' four kinds", [geometry._pool(mliq, f, v, n)[1] for f, v, n in ((0, 1, True), (0x80000, 1, True), (0, 3, True), (0, 3, False), (0, 2, False))] == [13, 14, 19, 20, 19])

    class Kinds:
        kind = staticmethod(lambda type_id: {7: 3}.get(type_id, 1))
        format = staticmethod(lambda type_id, obj: 0)

    def chunk(tag, data):
        return tag[::-1].encode("latin-1") + struct.pack("<I", len(data)) + data
    # chunk 0 (the tile's north-west): water at 0 all over it, and magma at -7.5 under its quads (1..2, 1..2); its
    # attributes tire no one; chunk 1: water with no attributes
    layer = lambda kind, z, xo, yo, w, h: struct.pack("<HH2f4B2I", kind, 0, z, z, xo, yo, w, h, 0, 0)
    head = bytearray(256 * 12)
    body = layer(1, 0.0, 0, 0, 8, 8) + layer(7, -7.5, 1, 1, 2, 2) + struct.pack("<QQ", 0, 0) + layer(1, 2.0, 0, 0, 8, 8)
    struct.pack_into("<3I", head, 0, 256 * 12, 2, 256 * 12 + 48)
    struct.pack_into("<3I", head, 12, 256 * 12 + 64, 1, 0)

    class Storage:
        read = staticmethod(lambda fdid: chunk("MH2O", bytes(head) + body) if fdid == 1 else None)

    got = geometry.Tile(Storage, (1, 0), Kinds).liquids
    rows = {(int(r), int(c)): [] for r, c, z, k in got.tolist()}
    for r, c, z, k in got.tolist():
        rows[int(r), int(c)].append((z, int(k)))
    check("a chunk's layers: each quad of each layer its own (two over each other both kept), a chunk with no attributes the tiring sea",
          len(got) == 64 + 4 + 64 and rows[1, 1] == [(0.0, geometry.WATER), (-7.5, geometry.MAGMA)] and rows[0, 0] == [(0.0, geometry.WATER)]
          and rows[3, 12] == [(2.0, geometry.DEEP)] and (3, 16) not in rows)
    check("a tile whose file is not in the storage holds nothing", len(geometry.Tile(Storage, (2, 0), Kinds).liquids) == 0)

    # 11: the body between two samples. A platform 1.5 yards up from x = 300.3 on, over y from 100 to 140
    def joins(tile, low, high):
        """How many steps cross x = 300.3 between a node near height low and one near high."""
        d = {}
        build(tile, debug=d)
        E, M = d["S"], surfaces.PAD * surfaces.SUB
        i = int(300.3 / (UNIT / surfaces.SUB) - 0.5) + M   # the sample south of the line
        a, b = d["wa"], d["wb"]
        za, zb = d["nz"][a], d["nz"][b]
        return int(((d["ns"][a] // E == i) & (d["ns"][b] // E == i + 1) & (np.abs(za - low) < 0.1) & (np.abs(zb - high) < 0.1)).sum())
    stage = lambda: Flat().quad((300.3, 100, 1.5), (340, 100, 1.5), (340, 140, 1.5), (300.3, 140, 1.5))
    sheet = lambda t, lo, hi: t.quad((300.3, -5, lo), (300.3, TILE + 5, lo), (300.3, TILE + 5, hi), (300.3, -5, hi))
    check("a platform a jump up is stepped onto", joins(stage(), 0.0, 1.5) > 30)
    check("a wall 2 yards over the lower foot is no step, though half a yard over the higher", joins(sheet(stage(), 0.0, 2.0), 0.0, 1.5) == 0)
    check("a parapet a tenth of a yard over the platform is stepped over with it", joins(sheet(stage(), 0.0, 1.6), 0.0, 1.5) > 30)
    check("a fence a jump clears is stepped over", int(build(sheet(Flat(), -1.0, 1.5))["comps"][0]) == 1)
    check("a fence higher than a jump parts the ground", int(build(sheet(Flat(), -1.0, 1.7))["comps"][0]) == 2)
    check("a gap lower than a body is no way", int(build(sheet(Flat(), 1.5, 5.0))["comps"][0]) == 2)
    check("a gap a body's height is walked", int(build(sheet(Flat(), 2.0, 5.0))["comps"][0]) == 1)
    # off an edge: a floor 6 yards up from sample 196 on (x), and a bank of 55 degrees from its edge down to the
    # ground at sample 192: the floor's edge drops down the bank, four samples, to the ground at sample 191. A
    # parapet along the edge is jumped (the body leaves by a jump) when no higher than one; a wall across the
    # bank stops the slide when it stands over the sliding body's feet, which do not jump
    h = UNIT / surfaces.SUB

    def cliff():
        return Flat().quad((196 * h, -5, 6), (240, -5, 6), (240, TILE + 5, 6), (196 * h, TILE + 5, 6)).quad((192 * h, -5, 0), (196 * h, -5, 6), (196 * h, TILE + 5, 6), (192 * h, TILE + 5, 0))

    def down(tile):
        """the columns (cells along y) where the floor's edge drops to the ground at the bank's foot"""
        t, st = steps_of(build(tile))
        return {int(t["cell"][a[1]]) % 128 for k, a, b in st if k == "fall" and t["z"][a[1]] > 5 and int(t["cell"][b[1]]) // 128 == 191 // 4}
    wall_at = lambda t, x, lo, hi: t.quad((x, -5, lo), (x, TILE + 5, lo), (x, TILE + 5, hi), (x, -5, hi))
    check("a floor's edge drops down its bank to the ground, in every column", down(cliff()) == set(range(128)))
    check("a parapet a yard high on the edge: over it by a jump, and down", down(wall_at(cliff(), 196 * h + 0.02, 6.0, 7.0)) == set(range(128)))
    check("a parapet two yards high on the edge: no drop", down(wall_at(cliff(), 196 * h + 0.02, 6.0, 8.0)) == set())
    check("a wall across the bank, a yard over the feet sliding down it: no drop", down(wall_at(cliff(), 194 * h + 0.02, -1.0, 4.7)) == set())
    check("a wall across the bank, under the feet sliding down it: slid over", down(wall_at(cliff(), 194 * h + 0.02, -1.0, 3.0)) == set(range(128)))
    # a deck over deep water (x from 100 to 130, y from 100 to 140), a shelf half a yard under the water each side
    # of it along x (waded). The deck 0.9 over the water is a jump up from the shelf, the water under it swum: the
    # deck's samples hold the water's node and, over it, the deck's, and the shelf steps onto the deck at both
    # ends alike (from the lower sample and from the higher). No swimmer steps onto it, from beside or beneath:
    # a swimmer's feet are a swim under the water
    def deck(up):
        d = {}
        tile = Flat(lambda x, y: -10.0).water(0.0).quad((100, 100, up), (130, 100, up), (130, 140, up), (100, 140, up))
        for x0_, x1_ in ((60, 100), (130, 170)):
            tile.quad((x0_, 100, -0.5), (x1_, 100, -0.5), (x1_, 140, -0.5), (x0_, 140, -0.5))
        out = build(tile, debug=d)
        a, b = d["wa"], d["wb"]
        on = lambda n, z: np.abs(d["nz"][n] - z) < 0.01
        water = lambda n: d["kind"][n] == surfaces.WATER
        return out, [int((on(a, -0.5) & on(b, up)).sum()), int((on(a, up) & on(b, -0.5)).sum())], int((water(a) & on(b, up)).sum() + (on(a, up) & water(b)).sum()), d
    out, ends, swum, d = deck(0.9)
    check("a deck 0.9 yards over water: stepped onto from the shelf at both its ends alike (%s)" % ends, min(ends) > 30 and ends[0] == ends[1])
    check("a deck 0.9 yards over water: the water under it swum, its nodes stepping to each other",
          [k for z, k in surfaces_at(out, at, at)] == [surfaces.WATER, surfaces.GROUND]
          and int(((d["kind"][d["wa"]] == surfaces.WATER) & (d["kind"][d["wb"]] == surfaces.WATER) & (d["ns"][d["wa"]] // d["S"] - 16 == int(115 / h))).sum()) > 30)
    check("a deck 0.9 yards over water: no step onto it from the water, beside it or under it (%d)" % swum, swum == 0)
    check("a shelf half a yard under water: waded, and swum from where the water is deep",
          surfaces_at(out, int(80 / UNIT), at) == [(-0.5, surfaces.GROUND)] and int(out["comps"][0]) == 1)
    check("a deck 0.8 yards over water: a swimmer's head has room under it", [k for z, k in surfaces_at(deck(0.8)[0], at, at)] == [surfaces.WATER, surfaces.GROUND])
    check("a deck 0.5 yards over water: none", [k for z, k in surfaces_at(deck(0.5)[0], at, at)] == [surfaces.GROUND])
    check("a deck 0.2 yards over water: stepped onto by a swimmer, a jump from its feet", deck(0.2)[2] > 40)
    # a corner of shelf, deck and open water inside one cell: the cell's walk passes under the deck and onto it
    # (water to shelf to deck), so its samples under the deck are held twice and the deck there is a surface
    # of its own, stepped to inside the cell
    corner = Flat(lambda x, y: -10.0).water(0.0).quad((60, 90, -0.5), (98 * h, 90, -0.5), (98 * h, 140, -0.5), (60, 140, -0.5)).quad(
        (98 * h, 98 * h, 0.9), (130, 98 * h, 0.9), (130, 140, 0.9), (98 * h, 140, 0.9))
    out = build(corner)
    lv = reach.solve({(5, 5): out})[0]
    check("a corner of shelf, deck and water in one cell: two surfaces, the deck's stepped to inside the cell",
          [k for z, k in surfaces_at(out, 24, 24)] == [surfaces.GROUND, surfaces.GROUND] and (lv[5, 5]["walks"][:, 1] >= 2).any())
    kept(lv, {(5, 5): out})

    packed()
    real()
    for p in problems:
        print("FAILED: " + p)
    print("walking maps: %s" % ("ok" if not problems else "%d problems" % len(problems)))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
