"""Where a player can stand on a map tile, from its collision geometry (geometry.py). Pure: arrays in, arrays out.

The tile is sampled on a square grid of SUB samples a terrain quad's side (a quad is 4.17 yd, a
"cell"; the tile 128 cells). Tile frame: u = x - the tile's least x, v = y - its least y; sample
(i, j) stands at u = (i + 0.5) h, v = (j + 0.5) h; a cell is (i // SUB, j // SUB), numbered
I * 128 + J: the numbering Sources.lua's Ground answers in.

  1. hits: every surface over each sample: the terrain's one (none in a hole) and every model
     triangle's, each walkable or not by its slope (the game's limit: 50 degrees; cos 50 and tan 50
     are float constants in Wow.exe, each once) and the way it faces: a triangle facing down is the
     underside of something, never ground (a bridge's deck has one 1.6 yd under its top; counted as
     ground, undersides were a quarter of Blackrock Mountain's tile's nodes, floors no one stands on).
  2. links: between each pair of samples side by side, every model triangle crossing the vertical
     plane between them, as the height interval it fills there: what a wall is, which no sample
     sees.
  3. nodes: a walkable hit with nothing over it for HEIGHT yards. Water deeper than SWIM takes the
     ground under it away and, where the game does not tire the swimmer, is a node on its surface.
  4. steps: two nodes side by side walk to each other when their heights differ by STEP at most
     (a jump's reach) and no link interval stands in the body's way. Where a node has no step to
     a side, a body goes off its edge: down the surfaces too steep to stand on, sample by sample
     that way, to the first node, at most DROP under where it left: a drop, one way.
  5. the tile's walk components and its surfaces: a surface is a cell's nodes joined by steps of 4
     inside the cell (a floor over the ground, or ground a wall parts within the cell, is two), so
     a search over surfaces walks where the samples walk. A tile is worked out with PAD quads of
     each neighbour around it, so nothing is special at its edge: tiles join where the samples
     they share hold the same nodes (reach.py).
  6. the cell steps, what a search over cells walks: a surface steps to a surface of a cell side by
     side exactly where some step of 4 joins a node of the one to a node of the other, and drops to
     the surface a drop of 4 lands on; over the tile's edge to a margin node, whose surface reach.py
     finds in the neighbour.
"""
import math

import numpy as np
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import connected_components

from geometry import TILE, UNIT

SUB = 4
SLOPE = 50.0   # degrees: the steepest ground walked
HEIGHT = 1.9   # yards of room a body needs over its feet
STEP = 1.6     # yards up a jump gets
CLEAR = 0.6    # yards over the higher foot from where a thing between two samples is in the way
SWIM = 1.3     # yards of water that swim
DROP = 14.57   # yards a fall may be before it hurts
PAD = 4        # quads of each neighbour a tile is worked out with: as far as a fall slides down a bank
EPS = 0.1
K = 16384.0    # more than any height's span: a sample's or link's heights sort inside its own band
ZOFF = 6000.0

GROUND, WATER = 1, 2


def quads(tile):
    """A tile's terrain as grids in the tile frame (u, v rising): the quads' corner heights (129,129; nan where no
    chunk of the tile has the corner) and middle heights (128,128), whether each quad is there (128,128), the
    liquid's corner heights (129,129; nan none) and kind (128,128). A corner two chunks share is the later one's
    that is there."""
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
    return tuple(np.ascontiguousarray(m[::-1, ::-1]) for m in (outer, inner, there, tile.liquid_z, tile.liquid))


def widen(around):
    """The tile's quads with PAD more on every side from its neighbours: around[(du, dv)] is the quads of the tile
    du tiles further along u and dv along v (0, 0 the tile itself), None where the map has none. A missing
    neighbour's quads are not there."""
    n = 128 + 2 * PAD
    O = np.full((n + 1, n + 1), np.nan, np.float32)
    I = np.zeros((n, n), np.float32)
    T = np.zeros((n, n), bool)
    Z = np.full((n + 1, n + 1), np.nan, np.float32)
    Kd = np.zeros((n, n), np.uint8)
    # a neighbour gives its quads nearest us, laid in order of (du, dv): a line or corner tiles share is the same
    # tile's (the one furthest along u, then v that has a height or liquid there) in every build that holds it, so
    # tiles side by side work out the samples they share the same (two tiles' liquids can differ on their shared
    # line)
    part = {-1: (128 - PAD, 128, 0), 0: (0, 128, PAD), 1: (0, PAD, PAD + 128)}
    for du, dv in sorted(around):
        q = around[du, dv]
        if q is None:
            continue
        (a0, a1, ad), (b0, b1, bd) = part[du], part[dv]
        outer, inner, there, lz, kind = q
        qs = (slice(ad, ad + a1 - a0), slice(bd, bd + b1 - b0))
        vs = (slice(ad, ad + a1 - a0 + 1), slice(bd, bd + b1 - b0 + 1))
        I[qs], T[qs], Kd[qs] = inner[a0:a1, b0:b1], there[a0:a1, b0:b1], kind[a0:a1, b0:b1]
        for grid, mine in ((O, outer[a0:a1 + 1, b0:b1 + 1]), (Z, lz[a0:a1 + 1, b0:b1 + 1])):
            grid[vs] = np.where(np.isnan(mine), grid[vs], mine)
    return O, I, T, Z, Kd


def terrain(q, sub=SUB):
    """At the samples of the quads q (n by m): z, walkable, there, the liquid's surface (nan none) and its kind."""
    outer, inner, there_q, lz, kind = q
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
    corners = np.stack([lz[:-1, :-1], lz[1:, :-1], lz[:-1, 1:], lz[1:, 1:]])
    with np.errstate(invalid="ignore"):
        count = (~np.isnan(corners)).sum(0)
        wz = np.where(count > 0, np.nansum(corners, 0) / np.maximum(count, 1), np.nan)
    wz = np.where(kind > 0, wz, np.nan).astype(np.float32)
    up = lambda v: np.repeat(np.repeat(v, sub, 0), sub, 1)
    shape = (n * sub, m * sub)
    return z.reshape(shape).astype(np.float32), np.broadcast_to(walk, z.shape).reshape(shape), up(there_q), up(wz), up(kind)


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


def _blocked(blockers, link, wlo, whi):
    blink, blo, bkhi = blockers
    if not len(blink):
        return np.zeros(len(link), bool)
    at = np.searchsorted(bkhi, link * K + wlo + ZOFF, side="right")
    ok = at < len(blink)
    at = np.minimum(at, len(blink) - 1)
    return ok & (blink[at] == link) & (blo[at] < whi)


def build(q, triangles, x0, y0, sub=SUB, seeds=(), debug=None):
    """A tile's result (a dict of arrays). q: its quads widened by its neighbours' (quads, widen); triangles: the
    models' (n,3,3) in world yards, the neighbours' too where they reach the wider grid; x0, y0: the tile's
    least x and y; seeds: (x, y, z or None).

    The grid is the tile's S x S samples and M more on every side (E a side), the neighbours' nearest samples,
    worked out here exactly as each neighbour works them out: nothing is special at a tile's edge, a step or a
    drop over it is one inside this grid, and the tiles join where the samples they share hold the same nodes
    ("margin": the nodes outside the tile; "band": the tile's own within M of its edge; each a row of sample
    i, j in the tile's frame, height, component and surface, -1 in the margin).

    The result: the surfaces, sorted by cell then height ("cell", "z" their nodes' mean, "kind", "nodes",
    "zmin", "zmax", "comp" the tile's component), "comps" (how many), "drops" (component pairs), the cell steps
    ("walk_in", "drop_in": pairs of surfaces; "walk_over", "drop_over": a surface and the margin node it ends at,
    i, j and height), "band", "margin", "seeds", "stats"."""
    S = 128 * sub
    M = PAD * sub
    E = S + 2 * M
    h = UNIT / sub
    slide = M
    tz, twalk, there, wz, wkind = terrain(q, sub)
    P = triangles.astype(np.float64) - np.array([x0 - M * h, y0 - M * h, 0.0])
    if len(P):
        lo, hi = P[:, :, :2].min(1), P[:, :, :2].max(1)
        P = P[(hi[:, 0] >= -h) & (hi[:, 1] >= -h) & (lo[:, 0] <= (E + 1) * h) & (lo[:, 1] <= (E + 1) * h)]
    n = np.cross(P[:, 1] - P[:, 0], P[:, 2] - P[:, 0])
    length = np.linalg.norm(n, axis=1)
    P, n, length = P[length > 0], n[length > 0], length[length > 0]
    walkable = n[:, 2] >= math.cos(math.radians(SLOPE)) * length

    # 1. hits
    t, j, a0, a1, z0, z1, up = _scan(P, h, E)
    row, i = _spread(np.maximum(np.ceil(a0 / h - 0.5), 0).astype(np.int64), np.minimum(np.floor(a1 / h - 0.5), E - 1).astype(np.int64))
    span = np.where(a1[row] > a0[row], a1[row] - a0[row], 1)
    hz = z0[row] + (z1[row] - z0[row]) * ((i + 0.5) * h - a0[row]) / span
    ts = np.flatnonzero(there.ravel())
    sample = np.concatenate([ts, i * E + j[row]])
    z = np.concatenate([tz.ravel()[ts], hz])
    walk = np.concatenate([twalk.ravel()[ts], walkable[t[row]]])
    key = sample * K + z + ZOFF
    order = np.argsort(key, kind="stable")
    sample, z, walk, key = sample[order], z[order], walk[order], key[order]

    # 2. links: i * E + j from (i, j) to (i + 1, j); E * E + i * E + j from (i, j) to (i, j + 1)
    li, lj, llo, lhi = _links(j, a0, a1, z0, z1, up, h, E)
    _, i2, b0, b1, c0, c1, up2 = _scan(P[:, :, [1, 0, 2]], h, E)
    mj, mi, mlo, mhi = _links(i2, b0, b1, c0, c1, up2, h, E)
    blockers = _merge(np.concatenate([li * E + lj, E * E + mi * E + mj]), np.concatenate([llo, mlo]), np.concatenate([lhi, mhi]))

    # 3. nodes
    above = np.searchsorted(key, key + EPS, side="right")
    ok = above < len(key)
    at = np.minimum(above, len(key) - 1)
    stand = walk & ~(ok & (sample[at] == sample) & (z[at] < z + HEIGHT))
    w = wz.ravel()
    wk = wkind.ravel()
    wet = wk[sample] > 0
    stand &= ~(wet & (z < w[sample] - SWIM))
    ns, nz = sample[stand], z[stand]
    keep = np.ones(len(ns), bool)
    keep[:-1] = ~((ns[1:] == ns[:-1]) & (nz[1:] - nz[:-1] <= EPS))
    ns, nz = ns[keep], nz[keep]
    kind = np.full(len(ns), GROUND, np.uint8)
    ws = np.flatnonzero(wk == 1)
    first = np.searchsorted(key, ws * K + w[ws] - SWIM + ZOFF)
    okf = first < len(key)
    first = np.minimum(first, max(len(key) - 1, 0))
    shallow = okf & (sample[first] == ws) & (z[first] <= w[ws] + 1.0) if len(key) else np.zeros(len(ws), bool)
    ws = ws[~shallow]
    ns = np.concatenate([ns, ws])
    nz = np.concatenate([nz, w[ws]])
    kind = np.concatenate([kind, np.full(len(ws), WATER, np.uint8)])
    nkey = ns * K + nz + ZOFF
    order = np.argsort(nkey, kind="stable")
    ns, nz, kind, nkey = ns[order], nz[order], kind[order], nkey[order]
    N = len(ns)
    ni, nj = ns // E, ns % E

    # 4. steps
    walks_a, walks_b, drops_a, drops_b = [], [], [], []

    def toward(di, dj):
        ti, tj = ni + di, nj + dj
        inside = np.flatnonzero((ti >= 0) & (ti < E) & (tj >= 0) & (tj < E))
        target = ti[inside] * E + tj[inside]
        link = (np.minimum(ni[inside], ti[inside]) * E + nj[inside]) if di else (E * E + ni[inside] * E + np.minimum(nj[inside], tj[inside]))
        at = np.searchsorted(nkey, target * K + nz[inside] + ZOFF)
        return inside, target, link, at

    for di, dj in ((1, 0), (0, 1), (-1, 0), (0, -1)):
        a, target, link, at = toward(di, dj)
        if not N:
            break
        near = np.zeros(len(a), bool)
        for off in (-1, 0):
            b = at + off
            ok = (b >= 0) & (b < N)
            b = np.clip(b, 0, N - 1)
            ok &= ns[b] == target
            dz = nz[b] - nz[a]
            top = np.maximum(nz[a], nz[b])
            if di + dj > 0:
                step = ok & (np.abs(dz) <= STEP)
                step[step] = ~_blocked(blockers, link[step], top[step] + CLEAR, top[step] + HEIGHT)
                walks_a.append(a[step])
                walks_b.append(b[step])
            near |= ok & (np.abs(dz) <= STEP)
        # no step that way: off the edge, down what is there (a bank too steep to stand on) to the first node
        origin = a[~near]
        cur_i, cur_j, cur_z = ni[origin] + di, nj[origin] + dj, nz[origin].copy()
        prev = ns[origin]
        for _ in range(slide):
            cur = cur_i * E + cur_j
            link = np.minimum(prev, cur) if di else E * E + np.minimum(prev, cur)
            go = ~_blocked(blockers, link, cur_z + CLEAR, cur_z + HEIGHT)
            under = np.searchsorted(key, cur * K + cur_z + EPS + ZOFF)
            over = np.minimum(under, len(key) - 1)
            go &= ~((under < len(key)) & (sample[over] == cur) & (z[over] < cur_z + HEIGHT))
            hit = np.maximum(under - 1, 0)
            zh = np.where((under > 0) & (sample[hit] == cur), z[hit], -np.inf)
            nb = np.searchsorted(nkey, cur * K + cur_z + EPS + ZOFF) - 1
            nbc = np.maximum(nb, 0)
            zn = np.where((nb >= 0) & (ns[nbc] == cur), nz[nbc], -np.inf)
            land = go & (zn >= zh - EPS) & (zn > -np.inf)
            fell = nz[origin] - zn
            good = land & (fell <= DROP) & (fell > EPS)
            drops_a.append(origin[good])
            drops_b.append(nbc[good])
            go &= ~land & (zh > -np.inf) & (nz[origin] - zh <= DROP)
            cur_i, cur_j = cur_i + di, cur_j + dj
            go &= (cur_i >= 0) & (cur_i < E) & (cur_j >= 0) & (cur_j < E)
            origin, prev, cur_i, cur_j, cur_z = origin[go], cur[go], cur_i[go], cur_j[go], zh[go]
            if not len(origin):
                break
    wa = np.concatenate(walks_a) if walks_a else np.zeros(0, np.int64)
    wb = np.concatenate(walks_b) if walks_b else np.zeros(0, np.int64)
    ncomp, comp = connected_components(coo_matrix((np.ones(len(wa), np.int8), (wa, wb)), shape=(N, N)), directed=False) if N else (0, np.zeros(0, np.int32))
    fa = np.concatenate(drops_a) if drops_a else np.zeros(0, np.int64)
    fb = np.concatenate(drops_b) if drops_b else np.zeros(0, np.int64)
    da, db = comp[fa], comp[fb]
    drops = np.unique(np.stack([da, db], 1)[da != db], axis=0) if len(da) else np.zeros((0, 2), np.int32)

    # 5. surfaces: of the tile's own samples, each a cell's nodes joined by steps inside the cell
    oi, oj = ni - M, nj - M
    mine = (oi >= 0) & (oi < S) & (oj >= 0) & (oj < S)
    own = np.flatnonzero(mine)
    owned = len(own)
    cellof = np.where(mine, (oi // sub) * 128 + oj // sub, -1)
    inside = mine[wa] & mine[wb] & (cellof[wa] == cellof[wb])
    at = np.full(N, -1, np.int64)
    at[own] = np.arange(owned)
    _, piece = connected_components(coo_matrix((np.ones(int(inside.sum()), np.int8), (at[wa[inside]], at[wb[inside]])),
                                               shape=(owned, owned)), directed=False) if owned else (0, np.zeros(0, np.int32))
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

    # 6. the cell steps: a surface steps to a surface of the cell side by side where a step joins a node of the one
    #    to a node of the other; a drop leads one way, to the surface it lands on (cells further on). A step
    #    belongs to the tile of its lower sample (u+ and v+ from it), a drop to the tile it leaves: one over an
    #    edge ends at a margin node, which reach.py resolves into the neighbour's own surface.
    surface = np.full(N, -1, np.int64)
    surface[own] = row[piece]

    def cell_steps(a, b):
        sa, sb = surface[a], surface[b]
        inner = (sa >= 0) & (sb >= 0) & (sa != sb)
        over = (sa >= 0) & (sb < 0)
        pairs_ = np.unique(np.stack([sa[inner], sb[inner]], 1), axis=0) if inner.any() else np.zeros((0, 2), np.int64)
        ends = np.stack([sa[over].astype(np.float64), oi[b[over]], oj[b[over]], nz[b[over]]], 1)
        return pairs_.astype(np.int32), np.unique(ends, axis=0) if len(ends) else np.zeros((0, 4))

    walk_in, walk_over = cell_steps(wa, wb)
    drop_in, drop_over = cell_steps(fa, fb)

    out = {
        "cell": pcell[rows].astype(np.uint16), "z": pz[rows].astype(np.float32), "kind": pkind[rows], "nodes": count[rows].astype(np.uint16),
        "zmin": pmin[rows].astype(np.float32), "zmax": pmax[rows].astype(np.float32), "comp": pcomp[rows].astype(np.int32),
        "comps": np.array([ncomp]), "drops": drops.astype(np.int32),
        "walk_in": walk_in, "walk_over": walk_over, "drop_in": drop_in, "drop_over": drop_over,
    }
    edge = mine & ((oi < M) | (oi >= S - M) | (oj < M) | (oj >= S - M))
    for name, mask in (("band", edge), ("margin", ~mine)):
        out[name] = np.stack([oi[mask].astype(np.float64), oj[mask], nz[mask], comp[mask], surface[mask]], 1) if N else np.zeros((0, 5))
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
        debug.update(ns=ns, nz=nz, kind=kind, comp=comp, sample=sample, z=z, walk=walk, blockers=blockers, wa=wa, wb=wb, fa=fa, fb=fb, surface=surface, S=E, h=h)
    return out
