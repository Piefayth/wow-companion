"""A map's walking mesh joined: its ADTs' Recast polygons (bake.py), the seams between ADTs, the drops resolved to
the polygons they land on, the walk components and their reach. What pack.py packs and Walk.lua reads.

    python -I tools/nav/mesh.py <map id>     joins the baked ADTs, prints the counts

    join(map id) -> Mesh

Frames. An ADT (tx, ty) is one Recast tile of 1024 cells of bake.CS a side; its vertices are Recast's (vx, vy, vz): vx
cells along world y from the ADT's least y, vy voxels (bake.CH) over its base, vz cells along world x from its least x.
So world y = y0 + vx * CS, x = x0 + vz * CS, z = base + vy * CH. The ADT further along world y is (tx - 1, ty), along
world x (tx, ty - 1).

Polygons (Recast's, convex, up to bake.NVP vertices, wound one way) are ground or water swum (area). Two polygons
of one ADT are joined across an edge they share: Recast's (the same two vertices), and open edges over the same two
columns whose heights agree within a climb at both ends, each the other's only such (Recast welds a vertex of two
regions only within 2 voxels, and on steep ground their contours give one corner heights further apart, which cut
ramps). Across an ADT's border a seam
joins them:
the edges of both ADTs on the border line (both vertices on it: bake.py's rcbake cuts every such edge at the same
columns on both sides), over the columns where they overlap, when they are one floor there: at an end where both
have a vertex (one column, seen from both ADTs) their heights agree within a climb (two floors over a column are
bake.HEIGHT apart, more than a climb); where they share no column, at both ends.

Drops (rcbake's links) are one way, off a ground polygon's open edge: the takeoff at the middle of piece `slot` of
`slots` along the edge; the landing the middle of a heightfield cell, on the polygon holding it whose height there
(the polygon's own, from its vertices' heights by its fan of triangles from vertex 0) is nearest the cell's within a
climb; where none holds it, the nearest polygon within bake.MAX_ERR cells (contour simplification moves a polygon's
edge at most that from the ground's), at its nearest point. A landing must lie under its takeoff and on another
polygon.

Components: polygons joined by edges and seams. Reach, per component: WALK (2) a walk from a fixed place
(places.seeds: the client's flight and transport nodes) gets there and back; DROP (1) only through drops; 0 not.
"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bake  # noqa: E402  (imports guard)
import numpy as np  # noqa: E402
from scipy.sparse import coo_matrix  # noqa: E402
from scipy.sparse.csgraph import connected_components  # noqa: E402

import geometry  # noqa: E402
import places  # noqa: E402

CS, CH, NVP, A_WATER = bake.CS, bake.CH, bake.NVP, bake.A_WATER
SPACING = round(bake.SPACING / CS)  # cells: rcbake's spacingCells, a drop's takeoffs' pieces (pack.takeoff, Walk.lua)
CELLS = 1024
CLIMB = math.floor(bake.STEP / CH)  # voxels: Recast keeps whole voxels
WALK, DROP = 2, 1
GRID = 32  # cells a side of a locate bucket: 32 x 32 buckets an ADT
LAND_REACH = bake.MAX_ERR  # cells: a landing off every polygon joins the nearest within this (contour simplification)
OFF = 3.0  # yards: Walk.lua's OFF, a place off the mesh joins its nearest polygon within this


class Adt:
    """One ADT's polygons: verts (n,3 int: vx, vy, vz), poly (m, NVP int, -1 past its count), count (m), area (m),
    nei (m, NVP: the polygon across each edge in this ADT, -1 none), links (rcbake's rows, until the join resolves them), x0, y0, base."""

    def __init__(self, tx, ty, sub):
        self.tx, self.ty = tx, ty
        cx, cy = geometry.corner(tx, ty)
        self.x0, self.y0 = cx - geometry.TILE, cy - geometry.TILE
        # heights in voxels: vertices over base (Walk.lua keeps it whole), rcbake's links over the heightfield's own
        self.base = int(round(float(sub["bmin"][1]) / CH))
        self.hf = float(sub["bmin"][1]) / CH
        self.verts = sub["verts"].astype(np.int64)
        P = sub["polys"].astype(np.int64)
        self.poly = np.where(P[:, :NVP] == 0xFFFF, -1, P[:, :NVP])
        self.count = (self.poly >= 0).sum(1)
        nei = P[:, NVP:]
        self.nei = np.where((nei == 0xFFFF) | (nei & 0x8000 > 0), -1, nei)
        self.area = sub["areas"].astype(np.int64)
        self.links = sub["links"]
        self.m = len(self.poly)
        self._weld()
        self._weld_tjunctions()
        if self.m:
            v = self.verts[np.maximum(self.poly, 0)]
            on = (self.poly >= 0)[:, :, None]
            self.lo = np.where(on, v, 1 << 30).min(1)
            self.hi = np.where(on, v, -(1 << 30)).max(1)
            self._buckets()

    @classmethod
    def from_unpacked(cls, tx, ty, u):
        """Construct an Adt's geometry for standing() from pack.unpack_tile()'s dict."""
        self = cls.__new__(cls)
        self.tx, self.ty = tx, ty
        cx, cy = geometry.corner(tx, ty)
        self.x0, self.y0 = cx - geometry.TILE, cy - geometry.TILE
        self.base = int(u["base"])
        self.verts = u["verts"]
        self.poly = u["poly"]
        self.count = (self.poly >= 0).sum(1)
        self.m = len(self.poly)
        if self.m:
            v = self.verts[np.maximum(self.poly, 0)]
            on = (self.poly >= 0)[:, :, None]
            self.lo = np.where(on, v, 1 << 30).min(1)
            self.hi = np.where(on, v, -(1 << 30)).max(1)
            self._buckets()
        return self

    def _weld(self):
        """Open edges joined where another polygon's open edge runs the same two columns the other way,
        their heights agree within a climb at one end and on average (Recast's getCornerHeight takes
        max over 4 connected spans, so a connected ramp portal's corner can skew up to 2*CLIMB while
        its other end agrees within CLIMB), and each is the other's only such edge."""
        V = self.verts
        groups = {}
        for i in range(self.m):
            n = self.count[i]
            for j in range(n):
                if self.nei[i, j] >= 0:
                    continue
                a, c = V[self.poly[i, j]], V[self.poly[i, (j + 1) % n]]
                ka, kc = (int(a[0]), int(a[2])), (int(c[0]), int(c[2]))
                groups.setdefault((min(ka, kc), max(ka, kc)), []).append((i, j, ka, kc, int(a[1]), int(c[1])))
        for edges in groups.values():
            if len(edges) < 2:
                continue
            only = {}
            for x, e in enumerate(edges):
                for y, f in enumerate(edges):
                    if f[2] == e[3] and f[3] == e[2]:
                        d0, d1 = abs(e[4] - f[5]), abs(e[5] - f[4])
                        if min(d0, d1) <= CLIMB and d0 + d1 <= 2 * CLIMB:
                            only[x] = y if x not in only else None
            for x, y in only.items():
                if y is not None and x < y and only.get(y) == x:
                    (i, j), (q, r) = edges[x][:2], edges[y][:2]
                    self.nei[i, j], self.nei[q, r] = q, i

    def _weld_tjunctions(self):
        """Close contour-simplification T-junctions: an open edge A->C facing a unique 2-edge open chain
        C->B->A where B lies strictly between A and C within LAND_REACH (maxErr) cells and heights agree
        within CLIMB. Inserts B into the polygon (splitting into two convex polygons if count == NVP or
        needed for convexity) and welds both halves."""
        V = self.verts
        if not self.m:
            return
        out_by_start = {}
        for i in range(self.m):
            n = int(self.count[i])
            for j in range(n):
                if self.nei[i, j] >= 0:
                    continue
                va, vc = int(self.poly[i, j]), int(self.poly[i, (j + 1) % n])
                a, c = V[va], V[vc]
                ka, kc = (int(a[0]), int(a[2])), (int(c[0]), int(c[2]))
                out_by_start.setdefault(ka, []).append((i, j, ka, kc, int(a[1]), int(c[1]), va, vc))

        def is_convex(vs):
            L = len(vs)
            if L < 3 or L > NVP:
                return False
            pts = V[vs]
            area2 = 0
            for k in range(L):
                a, b, c = pts[k], pts[(k + 1) % L], pts[(k + 2) % L]
                if a[0] == b[0] and a[2] == b[2]:
                    return False
                cr = int(b[0] - a[0]) * int(c[2] - a[2]) - int(b[2] - a[2]) * int(c[0] - a[0])
                if cr > 0:
                    return False
                area2 += int(a[0]) * int(b[2]) - int(a[2]) * int(b[0])
            return area2 != 0

        cands = []
        used_edges = set()
        for i in range(self.m):
            n = int(self.count[i])
            for j in range(n):
                if self.nei[i, j] >= 0:
                    continue
                va, vc = int(self.poly[i, j]), int(self.poly[i, (j + 1) % n])
                a, c = V[va], V[vc]
                ka, kc = (int(a[0]), int(a[2])), (int(c[0]), int(c[2]))
                ya, yc = int(a[1]), int(c[1])
                dx, dz = kc[0] - ka[0], kc[1] - ka[1]
                L2 = dx * dx + dz * dz
                if L2 == 0:
                    continue
                L = math.sqrt(L2)
                chains = []
                for e1 in out_by_start.get(kc, ()):
                    if e1[0] == i or abs(yc - e1[4]) > CLIMB:
                        continue
                    kb = e1[3]
                    if kb == ka or kb == kc:
                        continue
                    for e2 in out_by_start.get(kb, ()):
                        if e2[0] == i or e2[3] != ka or abs(ya - e2[5]) > CLIMB:
                            continue
                        if abs(e1[5] - e2[4]) > CLIMB:
                            continue
                        bx, bz = kb[0] - ka[0], kb[1] - ka[1]
                        t = (bx * dx + bz * dz) / L2
                        if not (0.0 < t < 1.0):
                            continue
                        if abs(dx * bz - dz * bx) / L > LAND_REACH:
                            continue
                        yh = ya + t * (yc - ya)
                        if abs(e1[5] - yh) > CLIMB or abs(e2[4] - yh) > CLIMB:
                            continue
                        chains.append((e1, e2))
                if len(chains) == 1:
                    e1, e2 = chains[0]
                    keys = ((i, j), (e1[0], e1[1]), (e2[0], e2[1]))
                    if not any(k in used_edges for k in keys) and self.area[i] == self.area[e1[0]] == self.area[e2[0]]:
                        used_edges.update(keys)
                        cands.append((i, j, e1, e2))
        if not cands:
            return

        touched_poly = set()
        poly_list = self.poly.tolist()
        count_list = self.count.tolist()
        nei_list = self.nei.tolist()
        area_list = self.area.tolist()
        links = self.links.copy() if len(self.links) else self.links
        drop_link = np.zeros(len(links), bool) if len(links) else None

        def fix_neighbor(nb, old_p, new_p, col_a, col_c):
            nn = count_list[nb]
            for r in range(nn):
                if nei_list[nb][r] == old_p:
                    u, w = V[poly_list[nb][r]], V[poly_list[nb][(r + 1) % nn]]
                    if (int(u[0]), int(u[2])) == col_c and (int(w[0]), int(w[2])) == col_a:
                        nei_list[nb][r] = new_p
                        return
            for r in range(nn):
                if nei_list[nb][r] == old_p:
                    nei_list[nb][r] = new_p
                    return

        for p, j, e1, e2 in cands:
            q1, r1, vb = e1[0], e1[1], e1[7]
            q2, r2 = e2[0], e2[1]
            if p in touched_poly or q1 in touched_poly or q2 in touched_poly:
                continue
            if nei_list[p][j] >= 0 or nei_list[q1][r1] >= 0 or nei_list[q2][r2] >= 0:
                continue
            n = count_list[p]
            ring = [poly_list[p][k] for k in range(n)]
            old_nei = [nei_list[p][k] for k in range(n)]
            ring_v = ring[:j + 1] + [vb] + ring[j + 1:]
            ring_n = old_nei[:j] + [q2, q1] + old_nei[j + 1:]
            ring_orig = list(range(j)) + [-1, -1] + list(range(j + 1, n))
            m = n + 1
            if m <= NVP and is_convex(ring_v):
                poly_list[p] = ring_v + [-1] * (NVP - m)
                count_list[p] = m
                nei_list[p] = ring_n + [-1] * (NVP - m)
                nei_list[q2][r2] = p
                nei_list[q1][r1] = p
                if len(links):
                    on_p = np.flatnonzero(links[:, 0] == p)
                    for idx in on_p:
                        oe = int(links[idx, 1])
                        if oe == j:
                            drop_link[idx] = True
                        elif oe > j:
                            links[idx, 1] = oe + 1
                touched_poly.update((p, q1, q2))
                continue
            bi = j + 1
            split = None
            for step in range(2, m - 1):
                ki = (bi + step) % m
                h1_idx = [(bi + t) % m for t in range(step + 1)]
                h2_idx = [(ki + t) % m for t in range(m - step + 1)]
                h1_v = [ring_v[t] for t in h1_idx]
                h2_v = [ring_v[t] for t in h2_idx]
                if is_convex(h1_v) and is_convex(h2_v):
                    split = (h1_idx, h2_idx, h1_v, h2_v)
                    break
            if split is None:
                continue
            h1_idx, h2_idx, h1_v, h2_v = split
            p2 = len(poly_list)
            h1_n = [ring_n[t] for t in h1_idx[:-1]] + [p2]
            h2_n = [ring_n[t] for t in h2_idx[:-1]] + [p]
            poly_list[p] = h1_v + [-1] * (NVP - len(h1_v))
            count_list[p] = len(h1_v)
            nei_list[p] = h1_n + [-1] * (NVP - len(h1_n))
            poly_list.append(h2_v + [-1] * (NVP - len(h2_v)))
            count_list.append(len(h2_v))
            nei_list.append(h2_n + [-1] * (NVP - len(h2_n)))
            area_list.append(area_list[p])
            nei_list[q1][r1] = p
            nei_list[q2][r2] = p2
            orig_map = {}
            for new_e, ridx in enumerate(h1_idx[:-1]):
                oe = ring_orig[ridx]
                if oe >= 0:
                    orig_map[oe] = (p, new_e)
            for new_e, ridx in enumerate(h2_idx[:-1]):
                oe = ring_orig[ridx]
                if oe >= 0:
                    orig_map[oe] = (p2, new_e)
                    nb = ring_n[ridx]
                    if nb >= 0:
                        u, w = V[ring_v[ridx]], V[ring_v[(ridx + 1) % m]]
                        fix_neighbor(nb, p, p2, (int(u[0]), int(u[2])), (int(w[0]), int(w[2])))
            if len(links):
                on_p = np.flatnonzero(links[:, 0] == p)
                for idx in on_p:
                    oe = int(links[idx, 1])
                    if oe == j or oe not in orig_map:
                        drop_link[idx] = True
                    else:
                        links[idx, 0], links[idx, 1] = orig_map[oe]
            touched_poly.update((p, p2, q1, q2))

        self.poly = np.array(poly_list, np.int64)
        self.count = np.array(count_list, np.int64)
        self.nei = np.array(nei_list, np.int64)
        self.area = np.array(area_list, np.int64)
        self.m = len(self.poly)
        if len(links):
            self.links = links[~drop_link]

    def _buckets(self):
        """The polygons whose box meets each locate bucket."""
        b0 = np.clip(self.lo[:, [0, 2]] // GRID, 0, CELLS // GRID - 1)
        b1 = np.clip(self.hi[:, [0, 2]] // GRID, 0, CELLS // GRID - 1)
        rows = []
        for i in range(self.m):
            for bx in range(b0[i, 0], b1[i, 0] + 1):
                for bz in range(b0[i, 1], b1[i, 1] + 1):
                    rows.append((bx * (CELLS // GRID) + bz, i))
        r = np.array(rows, np.int64)
        r = r[np.lexsort((r[:, 1], r[:, 0]))]
        self.bucket_poly = r[:, 1]
        self.bucket_at = np.searchsorted(r[:, 0], np.arange((CELLS // GRID) ** 2 + 1))

    def edge(self, i, j):
        n = self.count[i]
        return self.verts[self.poly[i, j]], self.verts[self.poly[i, (j + 1) % n]]

    def holding(self, px, pz):
        """Per point (cells, float): [(polygon, its height there in voxels)] of the polygons holding it."""
        out = [[] for _ in range(len(px))]
        if not self.m:
            return out
        bx = np.clip(np.floor(px / GRID).astype(np.int64), 0, CELLS // GRID - 1)
        bz = np.clip(np.floor(pz / GRID).astype(np.int64), 0, CELLS // GRID - 1)
        key = bx * (CELLS // GRID) + bz
        for k in np.unique(key):
            pts = np.flatnonzero(key == k)
            cand = self.bucket_poly[self.bucket_at[k]:self.bucket_at[k + 1]]
            if not len(cand):
                continue
            inside, h = self.contains(cand, px[pts], pz[pts])
            for a, b in zip(*np.nonzero(inside)):
                out[pts[a]].append((int(cand[b]), float(h[a, b])))
        return out

    def contains(self, cand, px, pz):
        """(points x candidates) whether each candidate polygon holds each point (edges count as inside), and its
        height there (voxels; by the fan of triangles from vertex 0)."""
        P = self.poly[cand]
        n = self.count[cand]
        V = self.verts[np.maximum(P, 0)].astype(np.float64)  # (c, NVP, 3)
        nxt = np.where(np.arange(NVP)[None, :] + 1 < n[:, None], np.arange(NVP)[None, :] + 1, 0)
        W = np.take_along_axis(V, nxt[:, :, None], 1)
        ex, ez = W[:, :, 0] - V[:, :, 0], W[:, :, 2] - V[:, :, 2]
        dx = px[:, None, None] - V[None, :, :, 0]
        dz = pz[:, None, None] - V[None, :, :, 2]
        cr = ex[None] * dz - ez[None] * dx
        valid = (np.arange(NVP)[None, :] < n[:, None])[None]
        # Recast winds its polygons so every cross product of an edge and an inner point is <= 0 here
        inside = np.all(np.where(valid, cr <= 0, True), 2)
        h = np.full(inside.shape, np.nan)
        for t in range(1, NVP - 1):
            ok = t + 1 < n
            a, b, c = V[:, 0], V[:, t], V[:, np.minimum(t + 1, NVP - 1)]
            den = (b[:, 2] - c[:, 2]) * (a[:, 0] - c[:, 0]) + (c[:, 0] - b[:, 0]) * (a[:, 2] - c[:, 2])
            den = np.where(den == 0, np.nan, den)
            l1 = ((b[:, 2] - c[:, 2])[None] * (px[:, None] - c[:, 0][None]) + (c[:, 0] - b[:, 0])[None] * (pz[:, None] - c[:, 2][None])) / den[None]
            l2 = ((c[:, 2] - a[:, 2])[None] * (px[:, None] - c[:, 0][None]) + (a[:, 0] - c[:, 0])[None] * (pz[:, None] - c[:, 2][None])) / den[None]
            l3 = 1 - l1 - l2
            inn = ok[None] & (l1 >= 0) & (l2 >= 0) & (l3 >= 0) & np.isnan(h)
            h = np.where(inn, l1 * a[:, 1][None] + l2 * b[:, 1][None] + l3 * c[:, 1][None], h)
        mean = np.where(np.arange(NVP)[None, :] < n[:, None], V[:, :, 1], 0).sum(1) / n
        h = np.where(np.isnan(h), mean[None], h)
        return inside, h

    def nearest(self, px, pz, reach):
        """The nearest point of any polygon within reach cells of point (px, pz): [(polygon, x, z, height)] sorted."""
        out = []
        b0 = np.clip(np.floor((np.array([px, pz]) - reach) / GRID).astype(int), 0, CELLS // GRID - 1)
        b1 = np.clip(np.floor((np.array([px, pz]) + reach) / GRID).astype(int), 0, CELLS // GRID - 1)
        cand = set()
        for bx in range(b0[0], b1[0] + 1):
            for bz in range(b0[1], b1[1] + 1):
                k = bx * (CELLS // GRID) + bz
                cand.update(self.bucket_poly[self.bucket_at[k]:self.bucket_at[k + 1]].tolist())
        for i in sorted(cand):
            best = None
            for j in range(self.count[i]):
                a, b = (v.astype(np.float64) for v in self.edge(i, j))
                ex, ez = b[0] - a[0], b[2] - a[2]
                L = ex * ex + ez * ez
                t = 0.0 if L == 0 else min(1.0, max(0.0, ((px - a[0]) * ex + (pz - a[2]) * ez) / L))
                d = math.hypot(a[0] + t * ex - px, a[2] + t * ez - pz)
                if best is None or d < best[0]:
                    best = (d, a[0] + t * ex, a[2] + t * ez, a[1] + t * (b[1] - a[1]))
            if best[0] <= reach:
                out.append((best[0], i) + best[1:])
        out.sort()
        return [r[1:] for r in out]


def seam(A, B, ax):
    """The seams between A and B, B the next ADT along ax (0: world y, vx; 1: world x, vz): [(A's polygon, its edge,
    B's polygon, its edge, overlap's first column, last column)]."""
    k, col = (0, 2) if ax == 0 else (2, 0)

    def edges(D, line):
        out = []
        if not D.m:
            return out
        for i in np.flatnonzero((D.lo[:, k] <= line) & (D.hi[:, k] >= line)):
            for j in range(D.count[i]):
                if D.nei[i, j] >= 0:
                    continue
                a, b = D.edge(i, j)
                if a[k] == line and b[k] == line and a[col] != b[col]:
                    lo, hi = (a, b) if a[col] < b[col] else (b, a)
                    out.append((int(i), j, int(lo[col]), int(lo[1]), int(hi[col]), int(hi[1])))
        return out

    ea, eb = edges(A, CELLS), edges(B, 0)
    out = []
    for i, j, a0, ah0, a1, ah1 in ea:
        for q, r, b0, bh0, b1, bh1 in eb:
            lo, hi = max(a0, b0), min(a1, b1)
            if hi <= lo:
                continue
            # heights in world voxels: each ADT's base differs
            za = lambda c: A.base + ah0 + (ah1 - ah0) * (c - a0) / (a1 - a0)
            zb = lambda c: B.base + bh0 + (bh1 - bh0) * (c - b0) / (b1 - b0)
            # one floor where they agree within a climb at both ends of the overlap (as the weld's two ends)
            if abs(za(lo) - zb(lo)) <= CLIMB and abs(za(hi) - zb(hi)) <= CLIMB:
                out.append((i, j, q, r, lo, hi))
    return out


class Mesh:
    """A map joined: adts {(tx, ty): Adt}, offset {(tx, ty): its first global polygon}, seams {((tx, ty), ax):
    seam()'s rows}, drops (rows: takeoff ADT key index, polygon, edge, slot, slots, landing ADT key index, polygon,
    landing x, z in the landing ADT's cells), comp (per global polygon), reach (per component)."""


def join(map_id, log=print):
    """The baked ADTs of map_id joined (bake.py's cache)."""
    _, tiles = bake.setup(map_id)
    subs = {}
    for key in sorted(tiles):
        p = bake.path(map_id, *key)
        if not os.path.exists(p):
            raise SystemExit("%d_%d is not baked: python -I tools/nav/bake.py %d" % (key + (map_id,)))
        subs[key] = bake.load(p)[0]
    return joined(subs, places.seeds(map_id), log, map_id)


def joined(subs, seeds, log=print, map_id=None):
    """ADTs ({(tx, ty): rcbake's tile}) joined, reach from seeds ([(x, y, z)]); map_id when they are bake.py's cache
    of that map (its drops are then resolved by workers)."""
    M = Mesh()
    M.map_id = map_id
    M.adts = {key: Adt(key[0], key[1], sub) for key, sub in subs.items()}
    keys = sorted(M.adts)
    M.keys = keys
    M.index = {k: i for i, k in enumerate(keys)}
    M.offset = np.r_[0, np.cumsum([M.adts[k].m for k in keys])].astype(np.int64)
    total = int(M.offset[-1])
    log("%d ADTs, %d polygons" % (len(keys), total))
    rows, cols = [np.zeros(0, np.int64)], [np.zeros(0, np.int64)]
    for k in keys:
        A = M.adts[k]
        if not A.m:
            continue
        i, j = np.nonzero(A.nei >= 0)
        rows.append(M.offset[M.index[k]] + i)
        cols.append(M.offset[M.index[k]] + A.nei[i, j])
    M.seams = {}
    for k in keys:
        A = M.adts[k]
        for ax, nk in ((0, (k[0] - 1, k[1])), (1, (k[0], k[1] - 1))):
            B = M.adts.get(nk)
            if B is None or not A.m or not B.m:
                continue
            s = seam(A, B, ax)
            M.seams[k, ax] = s
            if s:
                s = np.array(s, np.int64)
                rows += [M.offset[M.index[k]] + s[:, 0], M.offset[M.index[nk]] + s[:, 2]]
                cols += [M.offset[M.index[nk]] + s[:, 2], M.offset[M.index[k]] + s[:, 0]]
    log("%d seams" % sum(len(s) for s in M.seams.values()))
    r, c = np.concatenate(rows), np.concatenate(cols)
    n, M.comp = connected_components(coo_matrix((np.ones(len(r)), (r, c)), shape=(total, total)), directed=False)
    log("%d components" % n)
    M.drops = landings(M, log)
    for A in M.adts.values():
        del A.links  # the drops now
    col = lambda i: M.drops[:, i].astype(np.int64)
    fc = M.comp[M.offset[col(0)] + col(1)]
    tc = M.comp[M.offset[col(5)] + col(6)]
    M.comp_drops = np.unique(np.stack([fc, tc], 1)[fc != tc], axis=0).reshape(-1, 2)
    M.reach = reach(M, n, seeds)
    log("reach: %d components walked to, %d dropped to" % ((M.reach == WALK).sum(), (M.reach == DROP).sum()))
    return M


def landings(M, log):
    """Every drop resolved: rows (takeoff ADT index, polygon, edge, slot, slots, landing ADT index, polygon, x, z):
    the landing's x, z in its ADT's cells (float). A map read from bake.py's cache (M.map_id) is resolved by
    bake.JOBS workers, an ADT each at a time (each reads the ADTs it needs from the cache)."""
    keys = [k for k in M.keys if M.adts[k].m and len(M.adts[k].links)]
    map_id = getattr(M, "map_id", None)
    if map_id is not None and bake.JOBS > 1 and len(keys) > 1:
        import multiprocessing
        with multiprocessing.Pool(bake.JOBS, _worker, (map_id, M.index)) as pool:
            done = pool.map(_landed, keys, chunksize=8)
    else:
        done = [land(k, M.adts.get, M.index) for k in keys]
    out = [rows for rows, _ in done]
    n, lost = sum(len(r) for r in out), sum(lost for _, lost in done)
    log("%d drops, %d without a landing" % (n, lost))
    return np.concatenate(out) if out else np.zeros((0, 9), np.float32)


_work = {}


def _worker(map_id, index):
    _work.update(map_id=map_id, index=index, adts={})


def _adt(key):
    """A worker's ADT read from the cache, the last few hundred kept (its chunk's neighbours)."""
    adts = _work["adts"]
    if key not in adts:
        if len(adts) > 200:
            adts.clear()
        p = bake.path(_work["map_id"], *key)
        adts[key] = Adt(key[0], key[1], bake.load(p)[0]) if key in _work["index"] and os.path.exists(p) else None
    return adts[key]


def _landed(key):
    return land(key, _adt, _work["index"])


def land(k, adt, index):
    """ADT k's links resolved (adt(key) -> its Adt or None): (rows as landings() gives them, how many found none)."""
    A = adt(k)
    L = A.links
    reach = LAND_REACH
    lost = 0
    # (one array an ADT, of float32, exact for every field: seven million rows outgrow a process's memory otherwise)
    rows, m = np.zeros((len(L), 9), np.float32), 0
    # landing cell middles in this ADT's cells (the heightfield's border taken off), world height in voxels
    lx = L[:, 5] - bake.BORDER + 0.5
    lz = L[:, 6] - bake.BORDER + 0.5
    ly = A.hf + L[:, 7]
    take = A.hf + L[:, 4]
    # which ADT holds the landing
    sx, sz = np.floor(lx / CELLS).astype(np.int64), np.floor(lz / CELLS).astype(np.int64)
    for gx, gz in sorted(set(zip(sx.tolist(), sz.tolist()))):
        nk = (k[0] - gx, k[1] - gz)
        B = adt(nk)
        pick = np.flatnonzero((sx == gx) & (sz == gz))
        if B is None or not B.m:
            lost += len(pick)
            continue
        px, pz = lx[pick] - gx * CELLS, lz[pick] - gz * CELLS
        held = B.holding(px, pz)
        for n_, i in enumerate(pick):
            lvy = ly[i] - B.base
            got = [(abs(h - lvy), q, px[n_], pz[n_], h) for q, h in held[n_] if abs(h - lvy) <= CLIMB]
            if got:
                _, q, x, z, h = min(got)
            else:
                near = [(q, x, z, h) for q, x, z, h in B.nearest(px[n_], pz[n_], reach) if abs(h - lvy) <= CLIMB]
                if not near:
                    lost += 1
                    continue
                # (the landing stays its cell's middle, which says its ADT: pack.py and Walk.lua)
                q, _, _, h = near[0]
                x, z = px[n_], pz[n_]
            if (nk == k and q == L[i, 0]) or h + B.base >= take[i]:
                lost += 1
                continue
            rows[m] = (index[k], L[i, 0], L[i, 1], L[i, 2], L[i, 3], index[nk], q, x, z)
            m += 1
    return rows[:m], lost


FLOOR = 2.0  # yards: a cell's surfaces closer than this are one floor (Walk.lua's FLOOR)


def surfaces(A, polys=None):
    """The Compendium's cells (128 an ADT a side, 8 cells of ours) as Walk.lua's T.GroundRead reads them: a polygon is
    a surface of a cell when it holds one of the cell's 4 x 4 sample points (at the middles of every 2 cells), at its
    height there (the triangle of its fan holding it), their mean. -> (cell I * 128 + J: I along x, J along y; z
    yards; water), sorted by cell then z; of polys only when given."""
    out = []
    for p in range(A.m) if polys is None else polys:
        n = A.count[p]
        V = A.verts[A.poly[p, :n]].astype(np.float64)
        sums = {}
        a = V[0]
        for t in range(1, n - 1):
            b, c = V[t], V[t + 1]
            den = (b[2] - c[2]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[2] - c[2])
            if den == 0:
                continue
            xs = np.arange(max(math.ceil((min(a[0], b[0], c[0]) - 1) / 2), 0), min(math.floor((max(a[0], b[0], c[0]) - 1) / 2), 511) + 1)
            zs = np.arange(max(math.ceil((min(a[2], b[2], c[2]) - 1) / 2), 0), min(math.floor((max(a[2], b[2], c[2]) - 1) / 2), 511) + 1)
            if not len(xs) or not len(zs):
                continue
            sx, sz = np.meshgrid(xs, zs, indexing="ij")
            X, Z = 2 * sx + 1.0, 2 * sz + 1.0
            l1 = ((b[2] - c[2]) * (X - c[0]) + (c[0] - b[0]) * (Z - c[2])) / den
            l2 = ((c[2] - a[2]) * (X - c[0]) + (a[0] - c[0]) * (Z - c[2])) / den
            l3 = 1 - l1 - l2
            ok = (l1 >= 0) & (l2 >= 0) & (l3 >= 0)
            h = (l1 * (A.base + a[1]) + l2 * (A.base + b[1]) + l3 * (A.base + c[1])) * CH
            for cell, z in zip(((sz // 4) * 128 + sx // 4)[ok].tolist(), h[ok].tolist()):
                s = sums.setdefault(cell, [0.0, 0])
                s[0] += z
                s[1] += 1
        water = bool(A.area[p] == bake.A_WATER)
        out += [(cell, s / k, water) for cell, (s, k) in sums.items()]
    out.sort()
    if not out:
        return np.zeros(0, np.int64), np.zeros(0), np.zeros(0, bool)
    cell, z, water = zip(*out)
    return np.array(cell, np.int64), np.array(z), np.array(water, bool)


def cells(A, polys=None):
    """T.GroundRead's kinds (1 ground, 2 water swum, 0 neither), spread (yards between a cell's highest and lowest
    surface, at most 255) and floors ({cell: [z, ...]} where more than one: a floor begins where a surface is more
    than FLOOR over the one under it) of A's surfaces (of polys only when given), cells I * 128 + J."""
    cell, z, water = surfaces(A, polys)
    kinds = np.zeros(128 * 128, np.uint8)
    kinds[cell[water]] = 2
    kinds[cell[~water]] = 1
    spread = np.zeros(128 * 128, np.uint8)
    floors = {}
    for c in np.unique(cell):
        zz = z[cell == c]
        spread[c] = min(255, math.floor(zz[-1] - zz[0]))
        fl = [zz[0]] + [zz[i] for i in range(1, len(zz)) if zz[i] - zz[i - 1] > FLOOR]
        if len(fl) > 1:
            floors[int(c)] = fl
    return kinds, spread, floors


def standing(M, x, y, z=None):
    """The global polygons standing at world point x, y (Walk.lua's exact standing() rule):
    polygons holding (x, y), chosen by vertex height range [lo - CLIMB, hi + CLIMB] and nearest
    surface height when z is given; else the single nearest polygon within OFF yards (with the
    same height range check when z is given)."""
    tx, ty = 31 - math.floor(y / geometry.TILE), 31 - math.floor(x / geometry.TILE)
    if tx < 0 or tx > 63 or ty < 0 or ty > 63:
        return []
    A = M.adts.get((tx, ty))
    if A is None or not A.m:
        return []
    px, pz = (y - A.y0) / CS, (x - A.x0) / CS
    held = A.holding(np.array([px]), np.array([pz]))[0]
    if held:
        if z is not None:
            hz = z / CH
            best = None
            for q, h in held:
                lo, hi = A.base + int(A.lo[q, 1]) - CLIMB, A.base + int(A.hi[q, 1]) + CLIMB
                if lo <= hz <= hi:
                    d = abs((A.base + h) - hz)
                    if best is None or d < best[0]:
                        best = (d, q)
            if best is not None:
                return [int(M.offset[M.index[tx, ty]] + best[1])]
        else:
            return [int(M.offset[M.index[tx, ty]] + q) for q, _ in held]
    r = OFF / CS
    best = None
    for dx in (-1, 0, 1):
        for dz in (-1, 0, 1):
            qx, qz = px - dx * CELLS, pz - dz * CELLS
            if (dx == 0 and dz == 0) or (-r <= qx <= CELLS + r and -r <= qz <= CELLS + r):
                nk = (tx - dx, ty - dz)
                B = M.adts.get(nk)
                if B is None or not B.m:
                    continue
                for q, sx, sz, _ in B.nearest(qx, qz, r):
                    if z is not None:
                        hz = z / CH
                        lo, hi = B.base + int(B.lo[q, 1]) - CLIMB, B.base + int(B.hi[q, 1]) + CLIMB
                        if not (lo <= hz <= hi):
                            continue
                    dd = math.hypot(sx - qx, sz - qz)
                    if dd <= r and (best is None or dd < best[0]):
                        best = (dd, int(M.offset[M.index[nk]] + q))
                    break
    return [best[1]] if best is not None else []


def locate(M, x, y, z=None):
    """The global polygons standing at world point x, y: with z, the one whose height there is nearest within a
    climb; without, every one holding it."""
    tx, ty = int(32 - y // geometry.TILE) - 1, int(32 - x // geometry.TILE) - 1
    A = M.adts.get((tx, ty))
    if A is None or not A.m:
        return []
    px, pz = np.array([(y - A.y0) / CS]), np.array([(x - A.x0) / CS])
    held = A.holding(px, pz)[0]
    if z is not None:
        vz = z / CH - A.base
        held = sorted((abs(h - vz), q) for q, h in held if abs(h - vz) <= CLIMB)[:1]
        return [int(M.offset[M.index[tx, ty]] + q) for _, q in held]
    return [int(M.offset[M.index[tx, ty]] + q) for q, _ in held]


def reach(M, n, points):
    seeds = set()
    for x, y, z in points:
        seeds.update(int(M.comp[g]) for g in locate(M, x, y, z))
    out = np.zeros(n, np.uint8)
    adj = {}
    for a, b in M.comp_drops.tolist():
        adj.setdefault(a, []).append(b)
    out[list(seeds)] = WALK
    queue = list(seeds)
    while queue:
        c = queue.pop()
        for b in adj.get(c, ()):
            if not out[b]:
                out[b] = DROP
                queue.append(b)
    return out


if __name__ == "__main__":
    join(int(sys.argv[1]))
