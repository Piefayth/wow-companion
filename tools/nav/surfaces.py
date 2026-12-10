"""Where a player can stand on a map tile, from its collision geometry (geometry.py). Pure: arrays in, arrays out.

The tile is sampled on a square grid of SUB samples a terrain quad's side (a quad is 4.17 yd, a
"cell"; the tile 128 cells). Tile frame: u = x - the tile's least x, v = y - its least y; sample
(i, j) stands at u = (i + 0.5) h, v = (j + 0.5) h; a cell is (i // SUB, j // SUB), numbered
I * 128 + J: the numbering Travel's T.GroundRead answers in.

  1. hits: every surface over each sample: the terrain's one (none in a hole) and every model
     triangle's, each walkable or not by its slope (the game's limit: 50 degrees; cos 50 and tan 50
     are float constants in Wow.exe, each once) and the way it faces: a triangle facing down is the
     underside of something, never ground (a bridge's deck has one 1.6 yd under its top; counted as
     ground, undersides were a quarter of Blackrock Mountain's tile's nodes, floors no one stands on).
  2. links: between each pair of samples side by side, every model triangle over the line from the one to the
     other, as the height interval it fills there: what a wall is, which no sample sees.
  3. nodes: a walkable hit with nothing over it for HEIGHT yards. A hit under a liquid (the lowest liquid surface
     over it at its sample: the terrain's layers and the buildings' pools, a pool's only down to the floor of
     its group's box) is no node when it lies deeper than the liquid is waded: SWIM yards for water, not at
     all for magma and slime (LiquidType's sound bank says which a liquid is: all the client says of it;
     whether one burns is the server's). Water the game does not tire the swimmer in is a node on its surface
     where it is swum: nothing from SWIM under it (a bed that near is waded) to where a swimmer's head is,
     HEIGHT over its feet SWIM under; and not itself deep in another liquid (a layer under a layer).
  4. steps: two nodes side by side walk to each other when the body's feet on them (a node's height; a swimmer's
     are SWIM under the water it is a node of) differ by STEP at most (a jump's reach) and the body can cross
     between them: at some foot height from the higher of the two to STEP over the lower (what either reaches)
     no link interval lies from its feet up HEIGHT (what is within EPS over the feet is what they stand on).
     So water is left where the ground is within a jump of a swimmer's feet, not of the surface, and a
     swimmer under a deck does not step up through it. Every node of the next sample within STEP is tried,
     both ways the same. Where a node
     has no step to a side, a body goes off its edge (crossing the first link as a step does, by a jump if need
     be, the links after at the height it comes at): down the surfaces too steep to stand on, sample by sample
     that way, to the first node, at most DROP under where it left: a drop, one way. It never goes on along
     what lies deeper in a liquid than is waded: into water it ends on the water's node, into any other there
     is no drop.
  5. the tile's walk components and its surfaces: a surface is nodes of one cell joined by steps of 4 inside the
     cell that holds no sample twice (a floor over the ground, or ground a wall parts within the cell, is two;
     so is a cell's walk that climbs over itself: build's 5 says how its nodes are told apart), so a search
     over surfaces walks where the samples walk. A tile is worked out with PAD quads of each neighbour around
     it, so nothing is special at its edge: tiles join where the samples they share hold the same nodes
     (reach.py).
  6. the steps kept, at the samples' own resolution: for each surface the samples it holds (16 bits: bit
     (i % 4) * 4 + j % 4) and its own steps along u and along v (a bit the lower sample); for each two surfaces
     of the tile that steps join, cell side by side or the same cell, a row along u and one along v: the samples
     stepped from, 16 bits; each drop between two surfaces a row: the sample it leaves and how many samples
     along it lands; each step and drop over the tile's edge a row to its margin node, whose surface reach.py
     finds in the neighbour.
"""
import math

import numpy as np
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import connected_components

from geometry import MAGMA, UNIT, WATER as SWUM

SUB = 4
# HEIGHT, STEP, SWIM and DROP are not measured yet: starting values, each replaced by what play
# measures (docs/PLAN.md, the player, 2026-12-09)
SLOPE = 50.0   # degrees: the steepest ground walked
HEIGHT = 1.9   # yards of room a body needs over its feet
STEP = 1.6     # yards up a jump gets
SWIM = 1.3     # yards of water that swim
DROP = 14.57   # yards a fall may be before it hurts
PAD = 4        # quads of each neighbour a tile is worked out with: as far as a fall slides down a bank
EPS = 0.1
K = 16384.0    # more than any height's span: a sample's or link's heights sort inside its own band
ZOFF = 6000.0

GROUND, WATER = 1, 2


def quads(tile):
    """A tile's terrain as grids in the tile frame (u, v rising): the quads' corner heights (129,129; nan where no
    chunk of the tile has the corner) and middle heights (128,128), whether each quad is there (128,128), and
    its liquid quads (n,4: I, J, height, kind; a quad once a layer). A corner two chunks share is the later
    one's that is there."""
    H = np.where(tile.has[:, :, None], tile.heights + tile.base[:, :, 2:3], np.nan)
    outer = np.full((129, 129), np.nan, np.float32)
    inner = np.zeros((128, 128), np.float32)
    for r in range(9):
        for c in range(9):
            at = (slice(r, r + 128, 8), slice(c, c + 128, 8))
            outer[at] = np.where(np.isnan(H[:, :, r * 17 + c]), outer[at], H[:, :, r * 17 + c])
    for r in range(8):
        for c in range(8):
            inner[r::8, c::8] = H[:, :, r * 17 + 9 + c]
    there = np.repeat(np.repeat(tile.has, 8, 0), 8, 1) & ~tile.holes
    # the file's rows run south from the north, its columns east from the west: both fall in the tile frame
    wet = tile.liquids * np.array([-1, -1, 1, 1], np.float32) + np.array([127, 127, 0, 0], np.float32)
    return tuple(np.ascontiguousarray(m[::-1, ::-1]) for m in (outer, inner, there)) + (wet,)


def widen(around):
    """The tile's quads with PAD more on every side from its neighbours: around[(du, dv)] is the quads of the tile
    du tiles further along u and dv along v (0, 0 the tile itself), None where the map has none. A missing
    neighbour's quads are not there."""
    n = 128 + 2 * PAD
    O = np.full((n + 1, n + 1), np.nan, np.float32)
    I = np.zeros((n, n), np.float32)
    T = np.zeros((n, n), bool)
    wet = []
    # a neighbour gives its quads nearest us, laid in order of (du, dv): a line or corner tiles share is the same
    # tile's (the one furthest along u, then v that has a height there) in every build that holds it, so tiles
    # side by side work out the samples they share the same
    part = {-1: (128 - PAD, 128, 0), 0: (0, 128, PAD), 1: (0, PAD, PAD + 128)}
    for du, dv in sorted(around):
        q = around[du, dv]
        if q is None:
            continue
        (a0, a1, ad), (b0, b1, bd) = part[du], part[dv]
        outer, inner, there, liquid = q
        qs = (slice(ad, ad + a1 - a0), slice(bd, bd + b1 - b0))
        vs = (slice(ad, ad + a1 - a0 + 1), slice(bd, bd + b1 - b0 + 1))
        I[qs], T[qs] = inner[a0:a1, b0:b1], there[a0:a1, b0:b1]
        mine = outer[a0:a1 + 1, b0:b1 + 1]
        O[vs] = np.where(np.isnan(mine), O[vs], mine)
        ours = liquid[(liquid[:, 0] >= a0) & (liquid[:, 0] < a1) & (liquid[:, 1] >= b0) & (liquid[:, 1] < b1)]
        wet.append(ours + np.array([ad - a0, bd - b0, 0, 0], np.float32))
    return O, I, T, np.concatenate(wet) if wet else np.zeros((0, 4), np.float32)


def terrain(q, sub=SUB):
    """At the samples of the quads q (n by m): z, walkable, there."""
    outer, inner, there_q = q[:3]
    n, m = inner.shape
    h00, h10, h01, h11 = outer[:-1, :-1], outer[1:, :-1], outer[:-1, 1:], outer[1:, 1:]
    f = (np.arange(sub) + 0.5) / sub
    a = f[None, :, None, None]
    b = f[None, None, None, :]
    g = lambda v: v[:, None, :, None]
    h00, h10, h01, h11, hc = g(h00), g(h10), g(h01), g(h11), g(inner)
    blow = (b <= a) & (b <= 1 - a)
    bhigh = (b >= a) & (b >= 1 - a) & ~blow
    alow = (a <= b) & (a <= 1 - b) & ~blow & ~bhigh
    z = np.where(blow, h00 * (1 - a - b) + h10 * (a - b) + hc * (2 * b),
        np.where(bhigh, h01 * (b - a) + h11 * (a + b - 1) + hc * (2 - 2 * b),
        np.where(alow, h00 * (1 - a - b) + h01 * (b - a) + hc * (2 * a),
                 h10 * (a - b) + h11 * (a + b - 1) + hc * (2 - 2 * a))))
    ga = np.where(blow, h10 - h00, np.where(bhigh, h11 - h01, np.where(alow, 2 * hc - h00 - h01, h10 + h11 - 2 * hc)))
    gb = np.where(blow, 2 * hc - h00 - h10, np.where(bhigh, h01 + h11 - 2 * hc, np.where(alow, h01 - h00, h11 - h10)))
    walk = (ga * ga + gb * gb) <= (math.tan(math.radians(SLOPE)) * UNIT) ** 2
    shape = (n * sub, m * sub)
    return z.reshape(shape).astype(np.float32), np.broadcast_to(walk, z.shape).reshape(shape), np.repeat(np.repeat(there_q, sub, 0), sub, 1)


def _scan(P, h, S):
    """Each triangle of P (n,3,3: a, b, z) cut by the lines b = (j + 0.5) h: (t, j, a0, a1, z0, z1), a0 <= a1."""
    b = P[:, :, 1]
    jlo = np.maximum(np.ceil(b.min(1) / h - 0.5), 0).astype(np.int64)
    jhi = np.minimum(np.floor(b.max(1) / h - 0.5), S - 1).astype(np.int64)
    cnt = np.maximum(jhi - jlo + 1, 0)
    t = np.repeat(np.arange(len(P)), cnt)
    j = jlo[t] + np.arange(len(t)) - np.repeat(np.cumsum(cnt) - cnt, cnt)
    b0 = (j + 0.5) * h
    a0 = np.full(len(t), np.inf)
    a1 = np.full(len(t), -np.inf)
    z0 = np.zeros(len(t))
    z1 = np.zeros(len(t))
    zlo = np.full(len(t), np.inf)
    zhi = np.full(len(t), -np.inf)
    for e in range(3):
        pa, pb = P[t, e], P[t, (e + 1) % 3]
        d = pb[:, 1] - pa[:, 1]
        ok = (d != 0) & ((pa[:, 1] - b0) * (pb[:, 1] - b0) <= 0)
        f = np.where(ok, (b0 - pa[:, 1]) / np.where(d == 0, 1, d), 0)
        a = pa[:, 0] + f * (pb[:, 0] - pa[:, 0])
        z = pa[:, 2] + f * (pb[:, 2] - pa[:, 2])
        lo = ok & (a < a0)
        a0, z0 = np.where(lo, a, a0), np.where(lo, z, z0)
        hi = ok & (a > a1)
        a1, z1 = np.where(hi, a, a1), np.where(hi, z, z1)
        zlo, zhi = np.where(ok, np.minimum(zlo, z), zlo), np.where(ok, np.maximum(zhi, z), zhi)
    ok = a0 <= a1
    # an upright triangle is cut in one point of the line: its heights there are the cut's, not one of them
    up = ok & (a1 - a0 < 1e-6)
    z0, z1 = np.where(up, zlo, z0), np.where(up, zhi, z1)
    return t[ok], j[ok], a0[ok], a1[ok], z0[ok], z1[ok], up[ok]


def _spread(lo, hi):
    """For each row its integers lo..hi: (row, value)."""
    cnt = np.maximum(hi - lo + 1, 0)
    row = np.repeat(np.arange(len(lo)), cnt)
    return row, lo[row] + np.arange(len(row)) - np.repeat(np.cumsum(cnt) - cnt, cnt)


def _links(j, a0, a1, z0, z1, up, h, S):
    """The links (i to i + 1 on line j) a cut crosses: (i, j, lo, hi), i in 0..S-2."""
    lo = np.maximum(np.ceil(a0 / h - 1.5), 0).astype(np.int64)
    hi = np.minimum(np.floor(a1 / h - 0.5), S - 2).astype(np.int64)
    row, i = _spread(lo, hi)
    A0, A1, Z0, Z1 = a0[row], a1[row], z0[row], z1[row]
    span = np.where(A1 > A0, A1 - A0, 1)
    ca = np.maximum(A0, (i + 0.5) * h)
    cb = np.minimum(A1, (i + 1.5) * h)
    za = np.where(up[row], Z0, Z0 + (Z1 - Z0) * (ca - A0) / span)
    zb = np.where(up[row], Z1, Z0 + (Z1 - Z0) * (cb - A0) / span)
    return i, j[row], np.minimum(za, zb), np.maximum(za, zb)


def _merge(link, lo, hi):
    """A link's intervals joined where they touch: (link, lo, key of hi) sorted by link then height."""
    klo = link * K + lo + ZOFF
    order = np.argsort(klo, kind="stable")
    klo, khi, link = klo[order], (link * K + hi + ZOFF)[order], link[order]
    if not len(klo):
        return link, klo, khi
    run = np.maximum.accumulate(khi)
    first = np.concatenate([[True], klo[1:] > run[:-1] + EPS])
    last = np.concatenate([first[1:], [True]])
    return link[first], klo[first] - link[first] * K - ZOFF, run[last]


def _crossing(blockers, link, low, high):
    """Whether a body crosses each link at some foot height from low to high: no interval of the link from its
    feet up HEIGHT (one that ends within EPS over the feet is what they stand on). Tried at low, then on each
    interval in the way, in turn, while that is no higher than high."""
    blink, blo, bkhi = blockers
    free = np.zeros(len(link), bool)
    if not len(blink):
        return ~free
    h = np.array(low, np.float64)
    todo = np.arange(len(link))
    while len(todo):
        at = np.searchsorted(bkhi, link[todo] * K + h[todo] + EPS + ZOFF, side="right")
        ok = at < len(blink)
        at = np.minimum(at, len(blink) - 1)
        hit = ok & (blink[at] == link[todo]) & (blo[at] < h[todo] + HEIGHT)
        free[todo[~hit]] = True
        todo, at = todo[hit], at[hit]
        h[todo] = bkhi[at] - link[todo] * K - ZOFF
        todo = todo[h[todo] <= high[todo]]
    return free


def build(q, triangles, pools, x0, y0, sub=SUB, seeds=(), debug=None):
    """A tile's result (a dict of arrays). q: its quads widened by its neighbours' (quads, widen); triangles: the
    models' (n,3,3) in world yards, the neighbours' too where they reach the wider grid; pools: the buildings'
    liquids the same way (triangles, their kinds and floors: geometry.pools); x0, y0: the tile's least x and y; seeds:
    (x, y, z or None).

    The grid is the tile's S x S samples and M more on every side (E a side), the neighbours' nearest samples,
    worked out here exactly as each neighbour works them out: nothing is special at a tile's edge, a step or a
    drop over it is one inside this grid, and the tiles join where the samples they share hold the same nodes
    ("margin": the nodes outside the tile; "band": the tile's own within M of its edge; each a row of sample
    i, j in the tile's frame, height, component and surface, -1 in the margin; float32, which holds each
    exactly but the height, kept to a thousandth of a yard: a map's are a third of what reach.py holds at once).

    The result: the surfaces, sorted by cell then height ("cell", "z" their nodes' mean, "kind", "nodes",
    "zmin", "zmax", "comp" the tile's component, "held" the samples each holds, "along_u" and "along_v" its own
    steps: 16 bits each, 6 says which), "comps" (how many), "drops" (component pairs), the steps between
    surfaces ("walk_in": surface, way (0 along u, 1 along v), the surface stepped to, the samples stepped from
    (16 bits); "walk_over": surface, way, the sample left, then the margin node ended at, i, j and height;
    "drop_in": surface, way (u+, v+, u-, v-), the sample left, the samples along, the surface landed on;
    "drop_over": the same up to the end, then the margin node), "band", "margin", "seeds", "stats"."""
    if sub * sub > 16:
        raise ValueError("a surface's samples are kept as 16 bits: no more than 4 a cell's side")
    S = 128 * sub
    M = PAD * sub
    E = S + 2 * M
    h = UNIT / sub
    slide = M
    tz, twalk, there = terrain(q, sub)

    def here(t):
        """Triangles in the grid's frame, those that reach it: (the triangles, which they are)."""
        t = t.astype(np.float64) - np.array([x0 - M * h, y0 - M * h, 0.0])
        lo, hi = t[:, :, :2].min(1), t[:, :, :2].max(1)
        keep = (hi[:, 0] >= -h) & (hi[:, 1] >= -h) & (lo[:, 0] <= (E + 1) * h) & (lo[:, 1] <= (E + 1) * h)
        return t[keep], keep

    def over(t):
        """The samples triangles lie over: (which triangle, sample, its height there), and their cuts along u."""
        cuts = _scan(t, h, E)
        which, j, a0, a1, z0, z1, _ = cuts
        row, i = _spread(np.maximum(np.ceil(a0 / h - 0.5), 0).astype(np.int64), np.minimum(np.floor(a1 / h - 0.5), E - 1).astype(np.int64))
        span = np.where(a1[row] > a0[row], a1[row] - a0[row], 1)
        return which[row], i * E + j[row], z0[row] + (z1[row] - z0[row]) * ((i + 0.5) * h - a0[row]) / span, cuts

    P = here(triangles)[0]
    n = np.cross(P[:, 1] - P[:, 0], P[:, 2] - P[:, 0])
    length = np.linalg.norm(n, axis=1)
    P, n, length = P[length > 0], n[length > 0], length[length > 0]
    walkable = n[:, 2] >= math.cos(math.radians(SLOPE)) * length

    # 1. hits
    t, hs, hz, (_, j, a0, a1, z0, z1, up) = over(P)
    ts = np.flatnonzero(there.ravel())
    sample = np.concatenate([ts, hs])
    z = np.concatenate([tz.ravel()[ts], hz])
    walk = np.concatenate([twalk.ravel()[ts], walkable[t]])
    key = sample * K + z + ZOFF
    order = np.argsort(key, kind="stable")
    sample, z, walk, key = sample[order], z[order], walk[order], key[order]

    # 2. links: i * E + j from (i, j) to (i + 1, j); E * E + i * E + j from (i, j) to (i, j + 1)
    li, lj, llo, lhi = _links(j, a0, a1, z0, z1, up, h, E)
    _, i2, b0, b1, c0, c1, up2 = _scan(P[:, :, [1, 0, 2]], h, E)
    mj, mi, mlo, mhi = _links(i2, b0, b1, c0, c1, up2, h, E)
    blockers = _merge(np.concatenate([li * E + lj, E * E + mi * E + mj]), np.concatenate([llo, mlo]), np.concatenate([lhi, mhi]))

    # 3. nodes. The liquids' surfaces at the samples: the terrain's quads' (each over its samples) and the pools'
    f = np.arange(sub)
    wet = q[3]
    ws = ((wet[:, 0].astype(np.int64)[:, None, None] * sub + f[None, :, None]) * E + wet[:, 1].astype(np.int64)[:, None, None] * sub + f[None, None, :]).ravel()
    pt, pk = here(pools[0])
    t, ps, pz_, _ = over(pt)
    ws = np.concatenate([ws, ps])
    wz = np.concatenate([np.repeat(wet[:, 2].astype(np.float64), sub * sub), pz_])
    wk = np.concatenate([np.repeat(wet[:, 3].astype(np.uint8), sub * sub), pools[1][pk][t]])
    wfloor = np.concatenate([np.full(len(wet) * sub * sub, -np.inf), pools[2][pk][t]])
    wkey = ws * K + wz + ZOFF
    order = np.argsort(wkey, kind="stable")
    ws, wz, wk, wfloor, wkey = ws[order], wz[order], wk[order], wfloor[order], wkey[order]
    above = np.searchsorted(key, key + EPS, side="right")
    ok = above < len(key)
    at = np.minimum(above, len(key) - 1)
    stand = walk & ~(ok & (sample[at] == sample) & (z[at] < z + HEIGHT))

    def deep(keys, where, height):
        """Whether each place (a sample and height, as its key too) is deeper in its liquid, the lowest surface
        over it, than that is waded; and that surface's height."""
        if not len(ws):
            return np.zeros(len(keys), bool), np.zeros(len(keys))
        at = np.searchsorted(wkey, keys, side="right")
        ok = at < len(ws)
        at = np.minimum(at, len(ws) - 1)
        return ok & (ws[at] == where) & (height >= wfloor[at]) & (wz[at] - height > np.where(wk[at] >= MAGMA, 0.0, SWIM)), wz[at]

    sunk, top = deep(key, sample, z)
    stand &= ~sunk
    ns, nz = sample[stand], z[stand]
    kind = np.full(len(ns), GROUND, np.uint8)
    swum = np.flatnonzero((wk == SWUM) & ~deep(wkey, ws, wz)[0])
    first = np.searchsorted(key, ws[swum] * K + wz[swum] - SWIM + ZOFF)
    ok = first < len(key)
    first = np.minimum(first, max(len(key) - 1, 0))
    if len(key):
        swum = swum[~(ok & (sample[first] == ws[swum]) & (z[first] <= wz[swum] - SWIM + HEIGHT))]
    ns = np.concatenate([ns, ws[swum]])
    nz = np.concatenate([nz, wz[swum]])
    kind = np.concatenate([kind, np.full(len(swum), WATER, np.uint8)])
    nkey = ns * K + nz + ZOFF
    order = np.argsort(nkey, kind="stable")
    ns, nz, kind, nkey = ns[order], nz[order], kind[order], nkey[order]
    # (two surfaces of a sample within EPS, a model's doubled or two layers of water, are one node: the upper)
    keep = np.ones(len(ns), bool)
    keep[:-1] = ~((ns[1:] == ns[:-1]) & (nz[1:] - nz[:-1] <= EPS))
    ns, nz, kind, nkey = ns[keep], nz[keep], kind[keep], nkey[keep]
    N = len(ns)
    ni, nj = ns // E, ns % E

    # 4. steps
    feet = nz - np.where(kind == WATER, SWIM, 0.0)
    walks_a, walks_b, drops_a, drops_b, drops_w, drops_d = [], [], [], [], [], []
    for way, (di, dj) in enumerate(((1, 0), (0, 1), (-1, 0), (0, -1))):
        if not N:
            break
        ti, tj = ni + di, nj + dj
        inside = (ti >= 0) & (ti < E) & (tj >= 0) & (tj < E)
        a = np.flatnonzero(inside)
        target = ti[a] * E + tj[a]
        # (the nodes are in order of height: one whose feet are within STEP has its height within SWIM more)
        row, b = _spread(np.searchsorted(nkey, target * K + feet[a] - STEP - EPS + ZOFF), np.searchsorted(nkey, target * K + feet[a] + STEP + SWIM + EPS + ZOFF) - 1)
        a = a[row]
        near = np.abs(feet[b] - feet[a]) <= STEP
        a, b = a[near], b[near]
        link = np.minimum(ns[a], ns[b]) + (0 if di else E * E)
        step = _crossing(blockers, link, np.maximum(feet[a], feet[b]), np.minimum(feet[a], feet[b]) + STEP)
        a, b = a[step], b[step]
        if di + dj > 0:
            walks_a.append(a)
            walks_b.append(b)
        # no step that way: off the edge, down what is there (a bank too steep to stand on) to the first node
        inside[a] = False
        origin = np.flatnonzero(inside)
        cur_i, cur_j, cur_z = ni[origin] + di, nj[origin] + dj, feet[origin].copy()
        prev = ns[origin]
        high = cur_z + STEP
        for along in range(1, slide + 1):
            cur = cur_i * E + cur_j
            go = _crossing(blockers, np.minimum(prev, cur) + (0 if di else E * E), cur_z, high)
            under = np.searchsorted(key, cur * K + cur_z + EPS + ZOFF)
            over_ = np.minimum(under, len(key) - 1)
            go &= ~((under < len(key)) & (sample[over_] == cur) & (z[over_] < cur_z + HEIGHT))
            hit = np.maximum(under - 1, 0)
            there_ = (under > 0) & (sample[hit] == cur)
            zh = np.where(there_, z[hit], -np.inf)
            # where it comes to rest: the first node under it, nothing between; come deeper into a liquid than is
            # waded, the liquid's own node, on its surface
            into = there_ & sunk[hit]
            nb = np.searchsorted(nkey, cur * K + np.where(into, top[hit], cur_z) + EPS + ZOFF) - 1
            nbc = np.maximum(nb, 0)
            zn = np.where((nb >= 0) & (ns[nbc] == cur), nz[nbc], -np.inf)
            land = go & np.where(into, (kind[nbc] == WATER) & (zn >= top[hit] - EPS), zn >= zh - EPS) & (zn > -np.inf)
            fell = feet[origin] - zn
            good = land & (fell <= DROP) & (fell > EPS)
            drops_a.append(origin[good])
            drops_b.append(nbc[good])
            drops_w.append(np.full(int(good.sum()), way, np.int64))
            drops_d.append(np.full(int(good.sum()), along, np.int64))
            go &= ~land & there_ & ~into & (feet[origin] - zh <= DROP)
            cur_i, cur_j = cur_i + di, cur_j + dj
            go &= (cur_i >= 0) & (cur_i < E) & (cur_j >= 0) & (cur_j < E)
            origin, prev, cur_i, cur_j, cur_z = origin[go], cur[go], cur_i[go], cur_j[go], zh[go]
            high = cur_z
            if not len(origin):
                break
    wa = np.concatenate(walks_a) if walks_a else np.zeros(0, np.int64)
    wb = np.concatenate(walks_b) if walks_b else np.zeros(0, np.int64)
    ncomp, comp = connected_components(coo_matrix((np.ones(len(wa), np.int8), (wa, wb)), shape=(N, N)), directed=False) if N else (0, np.zeros(0, np.int32))
    fa = np.concatenate(drops_a) if drops_a else np.zeros(0, np.int64)
    fb = np.concatenate(drops_b) if drops_b else np.zeros(0, np.int64)
    da, db = comp[fa], comp[fb]
    drops = np.unique(np.stack([da, db], 1)[da != db], axis=0) if len(da) else np.zeros((0, 2), np.int32)

    # 5. surfaces: of the tile's own samples. A cell's nodes joined by steps inside the cell are a piece of it; a
    #    piece's nodes each have a turn, how many of the piece lie under them at their sample (0 nearly always: a
    #    piece passes over a sample twice where a step of the cell climbs onto what lies over it); a surface is a
    #    piece's nodes of one turn joined by those steps, so it holds a sample at most once.
    oi, oj = ni - M, nj - M
    mine = (oi >= 0) & (oi < S) & (oj >= 0) & (oj < S)
    own = np.flatnonzero(mine)
    owned = len(own)
    cellof = np.where(mine, (oi // sub) * 128 + oj // sub, -1)
    spot = (oi % sub) * sub + oj % sub   # a node's sample among its cell's
    inside = mine[wa] & mine[wb] & (cellof[wa] == cellof[wb])
    at = np.full(N, -1, np.int64)
    at[own] = np.arange(owned)

    def joined(a, b):
        return connected_components(coo_matrix((np.ones(len(a), np.int8), (at[a], at[b])), shape=(owned, owned)), directed=False)[1] if owned else np.zeros(0, np.int32)

    part = joined(wa[inside], wb[inside])
    by = np.lexsort((nz[own], part, ns[own]))
    group = ns[own][by] * (owned + 1) + part[by]
    start = np.concatenate([[True], group[1:] != group[:-1]]) if owned else np.zeros(0, bool)
    turn = np.zeros(N, np.int64)
    turn[own[by]] = np.arange(owned) - np.maximum.accumulate(np.where(start, np.arange(owned), 0))
    level = inside & (turn[wa] == turn[wb])
    piece = joined(wa[level], wb[level])
    P_ = int(piece.max()) + 1 if owned else 0
    count = np.bincount(piece, minlength=P_)
    pz = np.bincount(piece, weights=nz[own], minlength=P_) / np.maximum(count, 1)
    by = np.argsort(piece, kind="stable")
    starts = np.searchsorted(piece[by], np.arange(P_))
    pmin = np.minimum.reduceat(nz[own][by], starts) if P_ else np.zeros(0)
    pmax = np.maximum.reduceat(nz[own][by], starts) if P_ else np.zeros(0)
    pkind = np.full(P_, WATER, np.uint8)
    pkind[piece[kind[own] == GROUND]] = GROUND
    pcell = np.zeros(P_, np.int64)
    pcell[piece] = cellof[own]
    pcomp = np.zeros(P_, np.int64)
    pcomp[piece] = comp[own]
    rows = np.lexsort((pcomp, pz, pcell))
    row = np.empty(P_, np.int64)
    row[rows] = np.arange(P_)
    surface = np.full(N, -1, np.int64)
    surface[own] = row[piece]
    held = np.bincount(surface[own], weights=2.0 ** spot[own], minlength=P_).astype(np.uint16)

    # 6. the steps and drops by surface: a step of two nodes of one surface is a bit of the surface's own (along u,
    #    along v: the bit of the lower node's sample); the other steps between two surfaces of the tile are a row a
    #    way, a bit a step (the sample left); every drop between two surfaces is a row, and every step and drop
    #    that ends at a margin node ("over": the sample left, the node's sample i, j and height), which reach.py
    #    resolves into the neighbour's own surface. A step belongs to the tile of its lower sample (u+ and v+ from
    #    it), a drop to the tile it leaves.
    along = (nj[wb] != nj[wa]).astype(np.int64)   # 0 along u, 1 along v
    lower = mine[wa]
    same = lower & (surface[wa] == surface[wb])
    pairs = [np.bincount(surface[wa[same & (along == w)]], weights=2.0 ** spot[wa[same & (along == w)]], minlength=P_).astype(np.uint16) for w in (0, 1)]

    def rows_of(sel, a, b, *more):
        """(in, over): the rows of the steps or drops a -> b picked by sel, each surface, way..., then the end."""
        there = sel & mine[b]
        over = sel & ~mine[b]
        head = lambda m: [surface[a[m]]] + [v[m] for v in more]
        got = np.stack(head(there) + [surface[b[there]]], 1) if there.any() else np.zeros((0, len(more) + 2), np.int64)
        ends = np.stack([v.astype(np.float64) for v in head(over)] + [oi[b[over]], oj[b[over]], nz[b[over]]], 1) if over.any() else np.zeros((0, len(more) + 4))
        return np.unique(got, axis=0).astype(np.int32), np.unique(ends, axis=0)

    there = lower & ~same & mine[wb]
    # (the rows (surface, way, surface) in order, each one number: the tile's P_ surfaces a way)
    keys, at = np.unique((surface[wa[there]] * 2 + along[there]) * P_ + surface[wb[there]], return_inverse=True)
    pair = np.stack([keys // P_ // 2, keys // P_ % 2, keys % P_], 1)
    left = np.zeros(len(pair), np.int64)
    np.bitwise_or.at(left, at, 1 << spot[wa[there]])
    walk_in = np.concatenate([pair, left[:, None]], 1).astype(np.int32)
    walk_over = rows_of(lower & ~mine[wb], wa, wb, along, spot[wa])[1]
    fw = np.concatenate(drops_w) if drops_w else np.zeros(0, np.int64)
    fd = np.concatenate(drops_d) if drops_d else np.zeros(0, np.int64)
    drop_in, drop_over = rows_of(mine[fa] & (surface[fa] != surface[fb]), fa, fb, fw, spot[fa], fd)

    out = {
        "cell": pcell[rows].astype(np.uint16), "z": pz[rows].astype(np.float32), "kind": pkind[rows], "nodes": count[rows].astype(np.uint16),
        "zmin": pmin[rows].astype(np.float32), "zmax": pmax[rows].astype(np.float32), "comp": pcomp[rows].astype(np.int32),
        "held": held, "along_u": pairs[0], "along_v": pairs[1],
        "comps": np.array([ncomp]), "drops": drops.astype(np.int32),
        "walk_in": walk_in, "walk_over": walk_over, "drop_in": drop_in, "drop_over": drop_over,
    }
    edge = mine & ((oi < M) | (oi >= S - M) | (oj < M) | (oj >= S - M))
    for name, mask in (("band", edge), ("margin", ~mine)):
        out[name] = np.stack([oi[mask], oj[mask], nz[mask], comp[mask], surface[mask]], 1).astype(np.float32) if N else np.zeros((0, 5), np.float32)
    found = []
    for x, y, zs in seeds:
        si, sj = int((x - x0) / h) + M, int((y - y0) / h) + M
        near = np.flatnonzero((np.abs(ni - si) <= 2) & (np.abs(nj - sj) <= 2) & (kind == GROUND))
        if len(near):
            score = np.hypot(ni[near] - si, nj[near] - sj) * h + (np.abs(nz[near] - zs) * 2 if zs is not None else -nz[near] * 1e-3)
            found.append(int(comp[near[np.argmin(score)]]))
    out["seeds"] = np.array(sorted(set(found)), np.int32)
    out["stats"] = np.array([len(P), len(key), N, len(wa), len(blockers[0])])
    if debug is not None:
        debug.update(ns=ns, nz=nz, kind=kind, comp=comp, sample=sample, z=z, walk=walk, blockers=blockers, wa=wa, wb=wb, fa=fa, fb=fb, fw=fw, fd=fd, surface=surface, S=E, h=h)
    return out
