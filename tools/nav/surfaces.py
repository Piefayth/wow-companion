"""Where a player can stand on a map tile, from its collision geometry (geometry.py). Pure: arrays in, arrays out.

The tile is sampled on a square grid of SUB samples a terrain quad's side (a quad is 4.17 yd, a
"cell"; the tile 128 cells). Tile frame: u = x - the tile's least x, v = y - its least y; sample
(i, j) stands at u = (i + 0.5) h, v = (j + 0.5) h; a cell is (i // SUB, j // SUB), numbered
I * 128 + J: the numbering Sources.lua's Ground answers in.

  1. hits: every surface over each sample: the terrain's one (none in a hole) and every model
     triangle's, each walkable or not by its slope (the game's limit: 50 degrees; cos 50 and tan 50
     are float constants in Wow.exe, each once).
  2. links: between each pair of samples side by side, every model triangle crossing the vertical
     plane between them, as the height interval it fills there: what a wall is, which no sample
     sees.
  3. nodes: a walkable hit with nothing over it for HEIGHT yards. Water deeper than SWIM takes the
     ground under it away and, where the game does not tire the swimmer, is a node on its surface.
  4. steps: two nodes side by side walk to each other when their heights differ by STEP at most
     (a jump's reach) and no link interval stands in the body's way; one more than STEP and at
     most DROP over the other drops to it, one way.
  5. the tile's walk components, its cells' levels (a cell's nodes apart by more than LEVEL), and
     what its neighbours need to join it: the nodes along its four sides and its two far sides'
     links.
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
LEVEL = 2.0    # yards apart two nodes of a cell are two levels
EPS = 0.1
K = 16384.0    # more than any height's span: a sample's or link's heights sort inside its own band
ZOFF = 6000.0

GROUND, WATER = 1, 2


def terrain(tile, sub=SUB):
    """z (S,S), walkable (S,S), there (S,S) at the samples, and the liquid's surface (S,S; nan none) and kind."""
    H = tile.heights + tile.base[:, :, 2:3]
    outer = np.zeros((129, 129), np.float32)
    inner = np.zeros((128, 128), np.float32)
    for r in range(9):
        block = H[:, :, r * 17:r * 17 + 9]
        for c in range(9):
            outer[r:r + 128:8, c:c + 128:8] = block[:, :, c]
    for r in range(8):
        block = H[:, :, r * 17 + 9:r * 17 + 17]
        for c in range(8):
            inner[r::8, c::8] = block[:, :, c]
    there_q = np.repeat(np.repeat(tile.has, 8, 0), 8, 1) & ~tile.holes
    outer, inner, there_q = outer[::-1, ::-1], inner[::-1, ::-1], there_q[::-1, ::-1]
    h00, h10, h01, h11 = outer[:-1, :-1], outer[1:, :-1], outer[:-1, 1:], outer[1:, 1:]
    f = (np.arange(sub) + 0.5) / sub
    a = f[None, :, None, None]
    b = f[None, None, None, :]
    q = lambda m: m[:, None, :, None]
    h00, h10, h01, h11, hc = q(h00), q(h10), q(h01), q(h11), q(inner)
    blow = (b <= a) & (b <= 1 - a)
    bhigh = (b >= a) & (b >= 1 - a) & ~blow
    alow = (a <= b) & (a <= 1 - b) & ~blow & ~bhigh
    z = np.where(blow, h00 * (1 - a - b) + h10 * (a - b) + hc * (2 * b),
        np.where(bhigh, h01 * (b - a) + h11 * (a + b - 1) + hc * (2 - 2 * b),
        np.where(alow, h00 * (1 - a - b) + h01 * (b - a) + hc * (2 * a),
                 h10 * (a - b) + h11 * (a + b - 1) + hc * (2 - 2 * a))))
    ga = np.where(blow, h10 - h00, np.where(bhigh, h11 - h01, np.where(alow, 2 * hc - h00 - h01, h10 + h11 - 2 * hc)))
    gb = np.where(blow, 2 * hc - h00 - h10, np.where(bhigh, h01 + h11 - 2 * hc, np.where(alow, h01 - h00, h11 - h10)))
    S = 128 * sub
    walk = (ga * ga + gb * gb) <= (math.tan(math.radians(SLOPE)) * UNIT) ** 2
    there = np.repeat(np.repeat(there_q, sub, 0), sub, 1)
    lz = tile.liquid_z[::-1, ::-1]
    corners = np.stack([lz[:-1, :-1], lz[1:, :-1], lz[:-1, 1:], lz[1:, 1:]])
    kind = tile.liquid[::-1, ::-1]
    with np.errstate(invalid="ignore"):
        count = (~np.isnan(corners)).sum(0)
        wz = np.where(count > 0, np.nansum(corners, 0) / np.maximum(count, 1), np.nan)
    wz = np.where(kind > 0, wz, np.nan).astype(np.float32)
    up = lambda m: np.repeat(np.repeat(m, sub, 0), sub, 1)
    return z.reshape(S, S).astype(np.float32), np.broadcast_to(walk, z.shape).reshape(S, S), there, up(wz), up(kind)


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
    ok = a0 <= a1
    return t[ok], j[ok], a0[ok], a1[ok], z0[ok], z1[ok]


def _spread(lo, hi):
    """For each row its integers lo..hi: (row, value)."""
    cnt = np.maximum(hi - lo + 1, 0)
    row = np.repeat(np.arange(len(lo)), cnt)
    return row, lo[row] + np.arange(len(row)) - np.repeat(np.cumsum(cnt) - cnt, cnt)


def _links(j, a0, a1, z0, z1, h, S):
    """The links (i to i + 1 on line j) a cut crosses: (i, j, lo, hi), i in 0..S-1."""
    lo = np.maximum(np.ceil(a0 / h - 1.5), 0).astype(np.int64)
    hi = np.minimum(np.floor(a1 / h - 0.5), S - 1).astype(np.int64)
    row, i = _spread(lo, hi)
    A0, A1, Z0, Z1 = a0[row], a1[row], z0[row], z1[row]
    span = np.where(A1 > A0, A1 - A0, 1)
    ca = np.maximum(A0, (i + 0.5) * h)
    cb = np.minimum(A1, (i + 1.5) * h)
    za = Z0 + (Z1 - Z0) * (ca - A0) / span
    zb = Z0 + (Z1 - Z0) * (cb - A0) / span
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


def build(tile, x0, y0, sub=SUB, seeds=()):
    """A tile's result (a dict of arrays; see the module's text). x0, y0: its least x and y. seeds: (x, y, z or None)."""
    S = 128 * sub
    h = UNIT / sub
    tz, twalk, there, wz, wkind = terrain(tile, sub)
    P = tile.triangles.astype(np.float64) - np.array([x0, y0, 0.0])
    if len(P):
        lo, hi = P[:, :, :2].min(1), P[:, :, :2].max(1)
        P = P[(hi[:, 0] >= -h) & (hi[:, 1] >= -h) & (lo[:, 0] <= TILE + h) & (lo[:, 1] <= TILE + h)]
    n = np.cross(P[:, 1] - P[:, 0], P[:, 2] - P[:, 0])
    length = np.linalg.norm(n, axis=1)
    P, n, length = P[length > 0], n[length > 0], length[length > 0]
    walkable = np.abs(n[:, 2]) >= math.cos(math.radians(SLOPE)) * length

    # 1. hits
    t, j, a0, a1, z0, z1 = _scan(P, h, S)
    row, i = _spread(np.maximum(np.ceil(a0 / h - 0.5), 0).astype(np.int64), np.minimum(np.floor(a1 / h - 0.5), S - 1).astype(np.int64))
    span = np.where(a1[row] > a0[row], a1[row] - a0[row], 1)
    hz = z0[row] + (z1[row] - z0[row]) * ((i + 0.5) * h - a0[row]) / span
    ts = np.flatnonzero(there.ravel())
    sample = np.concatenate([ts, i * S + j[row]])
    z = np.concatenate([tz.ravel()[ts], hz])
    walk = np.concatenate([twalk.ravel()[ts], walkable[t[row]]])
    key = sample * K + z + ZOFF
    order = np.argsort(key, kind="stable")
    sample, z, walk, key = sample[order], z[order], walk[order], key[order]

    # 2. links: 0..S*S-1 from (i, j) to (i + 1, j); S*S.. from (i, j) to (i, j + 1)
    li, lj, llo, lhi = _links(j, a0, a1, z0, z1, h, S)
    t2, i2, b0, b1, y0_, y1_ = _scan(P[:, :, [1, 0, 2]], h, S)
    mj, mi, mlo, mhi = _links(i2, b0, b1, y0_, y1_, h, S)
    blockers = _merge(np.concatenate([li * S + lj, S * S + mi * S + mj]), np.concatenate([llo, mlo]), np.concatenate([lhi, mhi]))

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
    ni, nj = ns // S, ns % S

    # 4. steps
    walks_a, walks_b, drops_a, drops_b = [], [], [], []

    def toward(di, dj):
        ti, tj = ni + di, nj + dj
        inside = np.flatnonzero((ti >= 0) & (ti < S) & (tj >= 0) & (tj < S))
        target = ti[inside] * S + tj[inside]
        link = (np.minimum(ni[inside], ti[inside]) * S + nj[inside]) if di else (S * S + ni[inside] * S + np.minimum(nj[inside], tj[inside]))
        at = np.searchsorted(nkey, target * K + nz[inside] + ZOFF)
        return inside, target, link, at

    for di, dj in ((1, 0), (0, 1), (-1, 0), (0, -1)):
        a, target, link, at = toward(di, dj)
        if not N:
            break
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
            if off == -1:
                fall = ok & (dz < -STEP) & (dz >= -DROP)
                fall[fall] = ~_blocked(blockers, link[fall], nz[a][fall] + CLEAR, nz[a][fall] + HEIGHT)
                drops_a.append(a[fall])
                drops_b.append(b[fall])
    wa = np.concatenate(walks_a) if walks_a else np.zeros(0, np.int64)
    wb = np.concatenate(walks_b) if walks_b else np.zeros(0, np.int64)
    ncomp, comp = connected_components(coo_matrix((np.ones(len(wa), np.int8), (wa, wb)), shape=(N, N)), directed=False) if N else (0, np.zeros(0, np.int32))
    da = comp[np.concatenate(drops_a)] if drops_a else np.zeros(0, np.int32)
    db = comp[np.concatenate(drops_b)] if drops_b else np.zeros(0, np.int32)
    drops = np.unique(np.stack([da, db], 1)[da != db], axis=0) if len(da) else np.zeros((0, 2), np.int32)

    # 5. levels
    cell = (ni // sub) * 128 + nj // sub
    order = np.lexsort((nz, cell))
    c, zc, kc, cc = cell[order], nz[order], kind[order], comp[order]
    new = np.ones(N, bool)
    if N:
        new[1:] = (c[1:] != c[:-1]) | (zc[1:] - zc[:-1] > LEVEL)
    level = np.cumsum(new) - 1
    L = int(level[-1]) + 1 if N else 0
    count = np.bincount(level, minlength=L)
    lz = np.bincount(level, weights=zc, minlength=L) / np.maximum(count, 1)
    lmin = np.full(L, np.inf)
    lmax = np.full(L, -np.inf)
    np.minimum.at(lmin, level, zc)
    np.maximum.at(lmax, level, zc)
    lkind = np.full(L, WATER, np.uint8)
    lkind[level[kc == GROUND]] = GROUND
    pairs = np.unique(np.stack([level, cc], 1), axis=0) if N else np.zeros((0, 2), np.int64)

    out = {
        "cell": c[new].astype(np.uint16), "z": lz.astype(np.float32), "kind": lkind, "nodes": count.astype(np.uint16),
        "zmin": lmin.astype(np.float32), "zmax": lmax.astype(np.float32),
        "level_comp": pairs.astype(np.int32), "comps": np.array([ncomp]), "drops": drops.astype(np.int32),
    }
    for name, mask, pos in (("u0", ni == 0, nj), ("u1", ni == S - 1, nj), ("v0", nj == 0, ni), ("v1", nj == S - 1, ni)):
        out["side_" + name] = np.stack([pos[mask].astype(np.float64), nz[mask], comp[mask].astype(np.float64)], 1) if N else np.zeros((0, 3))
    blink, blo, bkhi = blockers
    bhi = bkhi - blink * K - ZOFF
    far_u = (blink < S * S) & (blink // S == S - 1)
    far_v = (blink >= S * S) & (blink % S == S - 1)
    out["far_u"] = np.stack([(blink[far_u] % S).astype(np.float64), blo[far_u], bhi[far_u]], 1)
    out["far_v"] = np.stack([((blink[far_v] - S * S) // S).astype(np.float64), blo[far_v], bhi[far_v]], 1)
    found = []
    for x, y, zs in seeds:
        si, sj = int((x - x0) / h), int((y - y0) / h)
        near = np.flatnonzero((np.abs(ni - si) <= 2) & (np.abs(nj - sj) <= 2) & (kind == GROUND))
        if len(near):
            score = np.hypot(ni[near] - si, nj[near] - sj) * h + (np.abs(nz[near] - zs) * 2 if zs is not None else -nz[near] * 1e-3)
            found.append(int(comp[near[np.argmin(score)]]))
    out["seeds"] = np.array(sorted(set(found)), np.int32)
    out["stats"] = np.array([len(P), len(key), N, len(wa), len(blink)])
    return out
