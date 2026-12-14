"""Our walking mesh as data addons: one string an ADT, and the map's components.

    python tools/guard.py tools/nav/pack.py <map id> [--measure]
        joins the baked ADTs (mesh.py) and writes addon/WowCompanion_Walk<map>/ (the map's part: reach, drops
        between components, which part holds each ADT) and addon/WowCompanion_Walk<map>_<n>/ (the ADTs, at most
        FILE, 384 KiB, a part), all load on demand, read by addon/WowCompanion_Travel/Walk.lua (a part when an ADT in it is first
        asked), and prints what they weigh; --measure prints what they would weigh and writes nothing. Each
        addon needs WowCompanion_Travel and is in the WowCompanion group.

    pack(M, K) -> the strings, with K landmarks' labels (bound.labels, MARKS unless given)
    tile_bytes(v, P, water, base, drops, comps, nei, regs, seams, groups, inlands, K, terrain) -> an ADT's bytes before compression;
    read back whole by unpack_tile(b, K) here, and in game by Walk.lua alone (tools/test_walkmaps.py holds each to
    what was packed)

An ADT's bytes (little endian; "planes": a field of n values w bytes wide written as its w byte planes, low first,
which zlib does well on). Vertices are ordered along a Morton curve of (vx, vz), each polygon begins at its least
vertex (its winding kept), polygons ordered by that vertex, then by their others: nearby things have nearby numbers.
    nv, np, nc, nj, ns, ng, ni  uint16 each: vertices, polygons, components, joins, seam rows, drop groups, incoming
              cross-ADT landing polygons
    base      int32: the ADT's base height, voxels (bake.CH): a vertex is (base + vy) * CH yards high
    nd        3 x uint32: the drops of each list (below)
    verts     vx, vz, vy (mesh.py's frame), each n x uint16 as planes, each the difference from the vertex before
              (mod 65536; the first from 0)
    kinds     np x uint8: the vertex count less 3 (bits 0-1), 4 when the polygon is water swum
    first     np x uint16 as planes: the polygon's first vertex, the difference from the polygon before's
    others    the polygons' other vertices in order, each as uint16 planes, the difference from its own first
    comp      np x uint16 as planes: the polygon's component, an index into
    comps     nc x uint32 as planes: the map's component numbers
    regions   np x uint16 as planes: the polygon's region in the ADT (bound.regions)
    drops     three lists, each sorted by takeoff polygon, edge, slot: those landing in the takeoff's region, in another
              region of the ADT, in another ADT; each the takeoff polygon (uint16 as planes, the difference from the
              drop before's in its list), edge (uint8: from the polygon's vertex `edge` to the next), slot (uint8: the
              takeoff is the middle of piece `slot` of the edge cut into ceil(its length in cells * 2 / SPACING
              cells) pieces of equal length), the landing cell's offset from the takeoff's cell (int16 as planes along
              vx, then along vz; the cells floor() of the takeoff point), the landing's polygon in the ADT holding
              that cell (uint16 as planes). The landing point is the middle of that cell.
    joins     the edges mesh.py's nei (Recast's and the weld's) joins otherwise than the shared-vertex rule (paired():
              edge a -> c of a polygon is across the first edge c -> a by polygon and edge): as planes, polygon
              (uint16), edge (uint8), the polygon across + 1 (uint16, 0 none), its edge (uint8)
    seams     the seams over the ADT's borders as this side has them (mesh.py's seam(), packed on both sides), sorted
              by border, first column, polygon: border (uint8: 1 vx = 0, 2 vx = 1024, 3 vz = 0, 4 vz = 1024),
              polygon (uint16 planes), edge (uint8), the overlap's first column (uint16 planes) and its columns
              (uint8), the polygon across (uint16 planes); then 2 * K landmark label planes of the rows' crossing
              points (K backward d(u, L), then K forward d(L, u)), uint16 planes, each the difference from the one before
    groups    the drops into other ADTs by takeoff polygon, edge and landing polygon (bound.py's drop groups), sorted:
              polygon (uint16 planes, the difference from the row before's), edge (uint8), the landing ADT (uint8:
              (its tx - this tx + 1) * 3 + its ty - this ty + 1), the landing polygon (uint16 planes), the group's arc
              (uint8, yards); then 2 * K landmark label planes of the landing polygons (K backward, K forward)
    inlands   the distinct polygons of this ADT receiving drops from other ADTs (sorted): polygon (uint16 planes,
              difference from the one before), then K forward landmark label planes d(L, q) (for the goal's forward
              ALT lower bound)
So the neighbours are mesh.py's exactly: Walk.lua applies the rule, then the rows. Where a point is (which polygons hold
it) is not packed: Walk.lua finds it when it locates a place on an ADT.
The tile ends with the bare terrain's 129² corner and 128² centre heights in two byte planes
(1/16 yard, biased by 32768; centre 65535 means not bare), then their total count as uint16, zero if absent.

The map's part: reach (a byte a component: 2 walked to from a fixed place, 1 by a drop only, 0 not), drops (pairs
of uint32 as planes: a component a drop leaves, the one it lands in) and parts (a byte an ADT, 64 x ty + tx, its
part, 0 none), each zlib then base64, marks (the landmarks the labels are of, K), and places (for each fixed travel
node, dock or lift, { x, y, z or false, comp, ... } so T.Approach and T.Walk read no ADT to know its
components). Strings are zlib (C_EncodingUtil.DecompressString's) in base64 (DecodeBase64's).
"""
import base64
import hashlib
import math
import os
import sys
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bound  # noqa: E402  (imports guard)
import mesh  # noqa: E402
import numpy as np  # noqa: E402
import places  # noqa: E402

# Maximum emitted ASCII Lua source per synchronous addon load, including LF.
FILE = 384 << 10
# bytes of raw data per zlib+base64 piece when a blob exceeds this: Walk.lua inflates one piece at a time so neither
# drops (~1 MB raw) nor large city ADTs (~600 KB raw) stall a frame
CHUNK = 64 << 10
# two-direction landmarks of the bound (tools/nav/bound.py): K backward + K forward = 16 uint16/node
MARKS = 8


TERRAIN_BYTES = 68098  # 2048 vbits + 4257*2 anchors + 12384*2 row4 deltas + 16384*2 inner residuals
_ROW4_NON_ANCHOR = (np.arange(129) % 4) != 0
_ROW4_LEFT = np.flatnonzero(_ROW4_NON_ANCHOR) - 1


def planes(a, width):
    b = np.ascontiguousarray(np.asarray(a).astype("<u%d" % width)).view(np.uint8).reshape(-1, width)
    return b"".join(b[:, k].tobytes() for k in range(width))


def zigzag16(a):
    """Bijective signed modular 16-bit delta -> unsigned zigzag uint16."""
    s = ((np.asarray(a, np.int64) + 32768) & 0xFFFF) - 32768
    return ((s << 1) ^ (s >> 63)) & 0xFFFF


def unzigzag16(u):
    u = np.asarray(u, np.int64)
    return (u >> 1) ^ -(u & 1)


def _per_poly_delta(poly, vals):
    out = np.empty(len(vals), np.int64)
    if len(vals):
        out[0] = vals[0]
        if len(vals) > 1:
            same = poly[1:] == poly[:-1]
            out[1:] = np.where(same, vals[1:] - vals[:-1], vals[1:])
    return out


def _per_poly_undelta(poly, deltas, mod=0):
    if not len(deltas):
        return np.zeros(0, np.int64)
    cs = np.cumsum(deltas, dtype=np.int64)
    starts = np.empty(len(poly), bool)
    starts[0] = True
    starts[1:] = poly[1:] != poly[:-1]
    idx = np.flatnonzero(starts)
    run_id = np.cumsum(starts) - 1
    run_base = np.zeros(len(idx), np.int64)
    if len(idx) > 1:
        run_base[1:] = cs[idx[1:] - 1]
    out = cs - run_base[run_id]
    return (out & 0xFFFF) if mod else out


def terrain_bytes_from_q(t):
    """Encode already-quantized 33025-element terrain height array (1/16 yd biased by 32768, 65535=invalid) in row4 O(1) lossless format."""
    if len(t) == 0:
        return b"\0\0"
    o = np.asarray(t[:129 * 129], np.int64).reshape(129, 129)
    inn = np.asarray(t[129 * 129:], np.int64).reshape(128, 128)
    valid = inn != 65535
    if not valid.any():
        return b"\0\0"
    vbits = np.packbits(valid.ravel(), bitorder="little").tobytes()
    anchors = o[:, ::4]
    deltas = o[:, _ROW4_NON_ANCHOR] - o[:, _ROW4_LEFT]
    mean4 = (o[:-1, :-1] + o[1:, :-1] + o[:-1, 1:] + o[1:, 1:]) >> 2
    res_i = np.where(valid, inn - mean4, 0)
    return (vbits + planes(anchors.ravel(), 2) + planes(zigzag16(deltas.ravel()), 2)
            + planes(zigzag16(res_i.ravel()), 2) + (33025).to_bytes(2, "little"))


def terrain_bytes(outer, inner, valid):
    if not valid.any():
        return b"\0\0"
    corners = np.zeros_like(outer, bool)
    for i in range(2):
        for j in range(2):
            corners[i:i+128, j:j+128] |= valid
    heights = np.r_[np.where(corners, outer, 0).ravel(), np.where(valid, inner, 0).ravel()]
    q = np.rint(heights*16) + 32768
    if not ((q >= 0) & (q < 65535)).all():
        raise ValueError("unrepresentable bare terrain")
    q[129*129:][~valid.ravel()] = 65535
    return terrain_bytes_from_q(q.astype(np.int64))


def morton(x, z):
    out = np.zeros(len(x), np.int64)
    for bit in range(11):
        out |= ((x >> bit) & 1) << (2 * bit) | ((z >> bit) & 1) << (2 * bit + 1)
    return out


def order(A):
    """The ADT renumbered: (verts in Morton order, polygons (m, NVP; -1 past the count) each begun at its least vertex,
    in order; the old number of each new polygon; for each old polygon, how far its vertices were turned)."""
    v = A.verts
    vo = np.lexsort((v[:, 1], morton(v[:, 0], v[:, 2])))
    new = np.empty(len(v), np.int64)
    new[vo] = np.arange(len(v))
    P = np.where(A.poly >= 0, new[np.maximum(A.poly, 0)], -1)
    turn = np.zeros(len(P), np.int64)
    for i in range(len(P)):
        n = A.count[i]
        turn[i] = int(np.argmin(P[i, :n]))
        P[i, :n] = np.roll(P[i, :n], -turn[i])
    po = np.lexsort([P[:, j] for j in range(mesh.NVP - 1, -1, -1)])
    return v[vo], P[po], po, turn


def tile_bytes(v, P, water, base, drops, comps, nei, regs, seams, groups, inlands, K, terrain):
    """An ADT's bytes: v (n,3) and P (m, NVP) as order() gives them, water (m bool), base (voxels), drops (rows:
    takeoff polygon, edge, slot, dx, dz, landing polygon, its list: 0 landing in the takeoff's region, 1 in another
    region of the ADT, 2 in another ADT; in order), comps (m) the map's
    component numbers, nei (m, NVP, 2: the polygon across each edge and its edge there, -1 none) in order()'s numbers,
    regs (m: the polygon's region in the ADT), seams (rows: border, polygon, edge, first column, last column, the
    polygon across; in order; and their points' labels, points x 2K), groups (rows: polygon, edge, the landing ADT's
    place, landing polygon, arc; in order; and their labels, rows x 2K), inlands (landing polygons sorted, labels ni x K)."""
    count = (P >= 0).sum(1)
    if len(v) > 65535 or len(P) > 65535:
        raise ValueError("more than 65535 vertices or polygons in an ADT")
    cu, local = np.unique(comps, return_inverse=True)
    kinds = (count - 3) | np.where(water, 4, 0)
    first = P[:, 0]
    others = [P[i, 1:count[i]] - P[i, 0] for i in range(len(P))]
    others = np.concatenate(others) if len(others) else np.zeros(0, np.int64)
    srows, slab = seams
    grows, glab = groups
    ipolys, ilab = inlands
    lists = [drops[drops[:, 6] == c] for c in range(3)]
    # the edges mesh.py joins otherwise than the shared-vertex rule does (the weld's, and Recast's few others)
    jp, jj = np.nonzero(np.any(nei != paired(P), 2))
    for n in (len(srows), len(grows), len(jp), len(ipolys)):
        if n > 65535:
            raise ValueError("more than 65535 seams, drop groups, joins or incoming landings in an ADT")
    parts = [np.array([len(v), len(P), len(cu), len(jp), len(srows), len(grows), len(ipolys)], "<u2").tobytes(),
             np.array([base], "<i4").tobytes(), np.array([len(D) for D in lists], "<u4").tobytes()]
    for c in (0, 2, 1):
        parts.append(planes(zigzag16(np.diff(v[:, c], prepend=0)), 2))
    parts += [kinds.astype(np.uint8).tobytes(), planes(np.diff(first, prepend=0) & 0xFFFF, 2), planes(others & 0xFFFF, 2),
              planes(local, 2), planes(cu, 4), planes(regs, 2)]
    for D in lists:
        if len(D):
            parts += [planes(np.diff(D[:, 0], prepend=0) & 0xFFFF, 2), D[:, 1].astype(np.uint8).tobytes(),
                      D[:, 2].astype(np.uint8).tobytes(),
                      planes(zigzag16(_per_poly_delta(D[:, 0], D[:, 3])), 2),
                      planes(zigzag16(_per_poly_delta(D[:, 0], D[:, 4])), 2),
                      planes(zigzag16(_per_poly_delta(D[:, 0], D[:, 5])), 2)]
    parts += [planes(jp, 2), jj.astype(np.uint8).tobytes(), planes(nei[jp, jj, 0] + 1, 2), (nei[jp, jj, 1] & 0xFF).astype(np.uint8).tobytes()]
    if len(srows):
        parts += [srows[:, 0].astype(np.uint8).tobytes(), planes(srows[:, 1], 2), srows[:, 2].astype(np.uint8).tobytes(),
                  planes(srows[:, 3], 2), (srows[:, 4] - srows[:, 3]).astype(np.uint8).tobytes(), planes(srows[:, 5], 2)]
        parts += [planes(zigzag16(np.diff(slab[:, i].astype(np.int64), prepend=0)), 2) for i in range(2 * K)]
    if len(grows):
        if (grows[:, 4] > 255).any():
            raise ValueError("a drop group's arc of more than 255 yards")
        parts += [planes(np.diff(grows[:, 0], prepend=0) & 0xFFFF, 2), grows[:, 1].astype(np.uint8).tobytes(),
                  grows[:, 2].astype(np.uint8).tobytes(), planes(grows[:, 3], 2), grows[:, 4].astype(np.uint8).tobytes()]
        parts += [planes(zigzag16(np.diff(glab[:, i].astype(np.int64), prepend=0)), 2) for i in range(2 * K)]
    if len(ipolys):
        parts.append(planes(np.diff(ipolys, prepend=0) & 0xFFFF, 2))
        parts += [planes(zigzag16(np.diff(ilab[:, i].astype(np.int64), prepend=0)), 2) for i in range(K)]
    parts.append(terrain)
    return b"".join(parts)


def takeoff(v, P, i, edge, slot):
    """The takeoff point (vx, vz, cells; float) of piece `slot` of polygon i's edge, as rcbake and Walk.lua find it."""
    n = int((P[i] >= 0).sum())
    a, b = v[P[i, edge]], v[P[i, (edge + 1) % n]]
    ex, ez = float(b[0] - a[0]), float(b[2] - a[2])
    slots = max(1, math.ceil(math.sqrt(ex * ex + ez * ez) * 2 / mesh.SPACING))
    t = (slot + 0.5) / slots
    return a[0] + t * ex, a[2] + t * ez


def takeoffs(v, P, p, edge, slot):
    """takeoff() of many drops at once: (vx, vz) arrays."""
    n = (P[p] >= 0).sum(1)
    a, b = v[P[p, edge]], v[P[p, (edge + 1) % n]]
    ex, ez = (b[:, 0] - a[:, 0]).astype(np.float64), (b[:, 2] - a[:, 2]).astype(np.float64)
    slots = np.maximum(1, np.ceil(np.sqrt(ex * ex + ez * ez) * 2 / mesh.SPACING))
    t = (slot + 0.5) / slots
    return a[:, 0] + t * ex, a[:, 2] + t * ez


def unpack_tile(b, K):
    """An ADT's bytes read back (K two-direction landmarks): dict(verts (n,3: vx, vy, vz), poly (m, NVP; -1 past),
    water (m bool), comps (m: the map's numbers), base, drops (rows: polygon, edge, slot, dx, dz, landing polygon, its
    list: 0 landing in the takeoff's region, 1 another region of the ADT, 2 another ADT), nei (m, NVP, 2), regs (m),
    seams (rows, labels 2K), groups (rows, labels 2K), inlands (polys, labels K)) as tile_bytes was given them."""
    nv, npl, nc, nj, ns, ng, ni = (int(c) for c in np.frombuffer(b, "<u2", 7, 0))
    base = int(np.frombuffer(b, "<i4", 1, 14)[0])
    counts = [int(c) for c in np.frombuffer(b, "<u4", 3, 18)]
    at = 30

    def take(count, width=1):
        nonlocal at
        out = sum(np.frombuffer(b, np.uint8, count, at + k * count).astype(np.int64) << (8 * k) for k in range(width))
        at += width * count
        return np.asarray(out, np.int64)

    def delta(count):
        return np.cumsum(take(count, 2)) & 0xFFFF

    def zdelta(count):
        return np.cumsum(unzigzag16(take(count, 2))) & 0xFFFF

    vx, vz, vy = (zdelta(int(nv)) for _ in range(3))
    kinds = take(int(npl))
    count = (kinds & 3) + 3
    first = delta(int(npl))
    others = take(int((count - 1).sum()), 2)
    P = np.full((int(npl), mesh.NVP), -1, np.int64)
    k = 0
    for i in range(int(npl)):
        P[i, 0] = first[i]
        P[i, 1:count[i]] = (first[i] + others[k:k + count[i] - 1]) & 0xFFFF
        k += count[i] - 1
    local = take(int(npl), 2)
    cu = take(nc, 4)
    regs = take(int(npl), 2)
    drops = []
    for cross, n in enumerate(counts):
        if n:
            poly = delta(n)
            edge, slot = take(n), take(n)
            dx = _per_poly_undelta(poly, unzigzag16(take(n, 2)))
            dz = _per_poly_undelta(poly, unzigzag16(take(n, 2)))
            lq = _per_poly_undelta(poly, unzigzag16(take(n, 2)), mod=65536)
            drops.append(np.stack([poly, edge, slot, dx, dz, lq, np.full(n, cross)], 1))
    drops = np.concatenate(drops) if drops else np.zeros((0, 7), np.int64)
    nei = paired(P)
    p, j, q, r = take(nj, 2), take(nj), take(nj, 2) - 1, take(nj)
    nei[p, j] = np.stack([q, np.where(q < 0, -1, r)], 1)
    srows, slab = np.zeros((0, 6), np.int64), np.zeros((0, 2 * K), np.int64)
    if ns:
        dr, sp, se, lo, ln, sq = take(ns), take(ns, 2), take(ns), take(ns, 2), take(ns), take(ns, 2)
        srows = np.stack([dr, sp, se, lo, lo + ln, sq], 1)
        pts = sum(crossings(int(c)) for c in ln)
        slab = np.stack([zdelta(pts) for _ in range(2 * K)], 1) if K else np.zeros((pts, 0), np.int64)
    grows, glab = np.zeros((0, 5), np.int64), np.zeros((0, 2 * K), np.int64)
    if ng:
        grows = np.stack([delta(ng), take(ng), take(ng), take(ng, 2), take(ng)], 1)
        glab = np.stack([zdelta(ng) for _ in range(2 * K)], 1) if K else np.zeros((ng, 0), np.int64)
    ipolys, ilab = np.zeros(0, np.int64), np.zeros((0, K), np.int64)
    if ni:
        ipolys = delta(ni)
        ilab = np.stack([zdelta(ni) for _ in range(K)], 1) if K else np.zeros((ni, 0), np.int64)
    count = int.from_bytes(b[-2:], "little")
    tbytes = TERRAIN_BYTES if count == 33025 else 0
    if count not in (0, 33025) or at + tbytes + 2 != len(b):
        raise ValueError("an ADT's bytes are not the shape its counts say")
    if count == 0:
        terrain = np.zeros(0, np.int64)
    else:
        vbits = np.unpackbits(np.frombuffer(b, np.uint8, 2048, at), bitorder="little").astype(bool).reshape(128, 128)
        at += 2048
        anchors = take(4257, 2).reshape(129, 33)
        deltas = unzigzag16(take(12384, 2)).reshape(129, 32, 3)
        res_i = unzigzag16(take(16384, 2)).reshape(128, 128)
        o = np.empty((129, 129), np.int64)
        o[:, ::4] = anchors
        o[:, 1::4] = (o[:, 0:-1:4] + deltas[:, :, 0]) & 0xFFFF
        o[:, 2::4] = (o[:, 1::4] + deltas[:, :, 1]) & 0xFFFF
        o[:, 3::4] = (o[:, 2::4] + deltas[:, :, 2]) & 0xFFFF
        mean4 = (o[:-1, :-1] + o[1:, :-1] + o[:-1, 1:] + o[1:, 1:]) >> 2
        inn = np.where(vbits, (mean4 + res_i) & 0xFFFF, 65535)
        terrain = np.r_[o.ravel(), inn.ravel()]
    return dict(terrain=terrain, verts=np.stack([vx, vy, vz], 1), poly=P, water=(kinds & 4) > 0, comps=cu[local], base=base, drops=drops,
                nei=nei, regs=regs, seams=(srows, slab), groups=(grows, glab), inlands=(ipolys, ilab))


def crossings(cols):
    """A seam overlap of cols columns' crossing points (bound.crossings, Walk.lua's)."""
    return bound.crossings(0, cols)


def paired(P):
    """The shared-vertex rule on P (order()'s): edge a -> c of each polygon is across the first edge c -> a, in order
    of polygon and edge (Recast's own adjacency, but for the few its contours split otherwise). (m, NVP, 2) as
    across() gives it."""
    count = (P >= 0).sum(1)
    I, J = np.nonzero(np.arange(mesh.NVP)[None, :] < count[:, None])
    a, c = P[I, J], P[I, (J + 1) % count[I]]
    key = a * 65536 + c
    o = np.lexsort((J, I, key))
    ks = key[o]
    at = np.searchsorted(ks, c * 65536 + a)
    hit = (at < len(ks)) & (ks[np.minimum(at, len(ks) - 1)] == c * 65536 + a)
    out = np.full((len(P), mesh.NVP, 2), -1, np.int64)
    w = o[at[hit]]
    out[I[hit], J[hit]] = np.stack([I[w], J[w]], 1)
    return out


def across(A, po, turn):
    """A's nei in order()'s numbers: (m, NVP, 2) the polygon across each edge and its edge there, -1 none. The edge
    there is the one of q joined back to p (of two, as Recast may split a side in two, the one over the same two
    columns the other way round)."""
    new = np.empty(A.m, np.int64)
    new[po] = np.arange(A.m)
    out = np.full((A.m, mesh.NVP, 2), -1, np.int64)
    I, J = np.nonzero(A.nei >= 0)
    Q = A.nei[I, J]
    key = I * A.m + Q
    o = np.argsort(key, kind="stable")
    ks = key[o]
    lo, hi = np.searchsorted(ks, Q * A.m + I), np.searchsorted(ks, Q * A.m + I, "right")
    if (hi == lo).any():
        raise ValueError("an edge joined one way only")
    R = J[o[lo]]
    for x in np.flatnonzero(hi - lo > 1):
        a, c = A.edge(I[x], J[x])
        for y in o[lo[x]:hi[x]]:
            u, w = A.edge(Q[x], J[y])
            if (u[[0, 2]] == c[[0, 2]]).all() and (w[[0, 2]] == a[[0, 2]]).all():
                R[x] = J[y]
    out[new[I], (J - turn[I]) % A.count[I]] = np.stack([new[Q], (R - turn[Q]) % A.count[Q]], 1)
    return out


def text(b):
    return base64.b64encode(zlib.compress(b, 9)).decode("ascii")


def chunked(b, chunk=CHUNK):
    """Compress b as one base64+zlib string if <= chunk bytes raw, else a list of chunk-sized pieces."""
    if not chunk or len(b) <= chunk:
        return text(b)
    return [text(b[i:i + chunk]) for i in range(0, len(b), chunk)]


def read_blob(v):
    """Decompress a single base64+zlib string, Python list/tuple of strings, or 1-based Lua table of strings."""
    if isinstance(v, str):
        return zlib.decompress(base64.b64decode(v))
    if isinstance(v, (list, tuple)):
        return b"".join(zlib.decompress(base64.b64decode(s)) for s in v)
    return b"".join(zlib.decompress(base64.b64decode(v[i])) for i in range(1, len(v) + 1))


def _lua_blob(v):
    if isinstance(v, str):
        return '"%s"' % v
    return "{" + ",".join('"%s"' % s for s in v) + "}"


def terrain_for(map_id, keys):
    """Only a complete client read may supply terrain, including on a terrain-only refresh."""
    if map_id is None:
        return {k: b"\0\0" for k in keys}  # synthetic meshes
    pending = set(keys)
    result = {}
    for k, outer, inner, valid in mesh.bake.bare_terrain(map_id, keys):
        pending.remove(k)
        result[k] = terrain_bytes(outer, inner, valid)
    if pending:
        raise ValueError(f"map {map_id}: missing ADTs {sorted(pending)}")
    return result


def fixed_contacts(map_id, tiles, head):
    lua = places.walker()
    directory = bytearray(4096)
    rows = {}
    for (tx, ty), blob in tiles.items():
        key = ty * 64 + tx
        directory[key] = 1
        rows[key] = blob
    lua.globals().WC.Travel.Maps[map_id] = lua.table_from(
        dict(head, parts=text(directory), tiles=rows), recursive=True)
    return places.contacts(lua, map_id)


def pack(M, K=None, log=None, B=None):
    """Serialize the mesh and derive fixed contacts from the final tile bytes."""
    K = MARKS if K is None else K
    B = B or bound.labels(M, K, log or (lambda s: None))
    used = np.zeros(len(M.reach), bool)
    used[M.comp] = True
    number = np.cumsum(used) - 1
    ordered = {k: order(M.adts[k]) for k in M.keys if M.adts[k].m}
    terrain = terrain_for(M.map_id, ordered)
    renumber = {}
    for k, (_, _, po, _) in ordered.items():
        renumber[k] = np.empty(len(po), np.int64)
        renumber[k][po] = np.arange(len(po))
    # the drops by takeoff ADT once, each ADT's a slice
    d = M.drops[np.argsort(M.drops[:, 0], kind="stable")]
    at = np.searchsorted(d[:, 0], np.arange(len(M.keys) + 1))
    keys = np.array(M.keys, np.int64).reshape(-1, 2)
    # each ADT's seams, from both sides: (border, polygon, edge, first column, last column, polygon across, first
    # point's label row, points) in old numbers
    sides = {k: [] for k in M.keys}
    for (k, ax), rows in M.seams.items():
        nk = (k[0] - 1, k[1]) if ax == 0 else (k[0], k[1] - 1)
        for (i, j, q, r, lo, hi), f in zip(rows, B.seams.get((k, ax), ())):
            m = bound.crossings(lo, hi)
            sides[k].append((2 if ax == 0 else 4, i, j, lo, hi, q, nk, f, m))
            sides[nk].append((1 if ax == 0 else 3, q, r, lo, hi, i, k, f, m))
    # each ADT's drop groups into another ADT, and each ADT's incoming cross-ADT landing polygons
    G = B.groups
    gl_b = B.labels[B.ns:]
    fl_s = B.flabels[:B.ns]
    fl_l = B.flabels[B.ns:]
    cross = np.flatnonzero(G[:, 0] != G[:, 3])
    gat = np.searchsorted(G[cross, 0], np.arange(len(M.keys) + 1))
    # incoming cross-ADT landings grouped by landing ADT
    co_l = cross[np.argsort(G[cross, 3], kind="stable")]
    iat = np.searchsorted(G[co_l, 3], np.arange(len(M.keys) + 1))
    out = {}
    for ki, k in enumerate(M.keys):
        if k not in ordered:
            continue
        A = M.adts[k]
        v, P, po, turn = ordered[k]
        D = d[at[ki]:at[ki + 1]]
        poly, edge, slot, li, lpoly = (D[:, c].astype(np.int64) for c in (1, 2, 3, 5, 6))
        p = renumber[k][poly]
        e = (edge - turn[poly]) % A.count[poly]
        tx, tz = takeoffs(v, P, p, e, slot)
        cx = np.floor(D[:, 7]).astype(np.int64) + (k[0] - keys[li, 0]) * mesh.CELLS
        cz = np.floor(D[:, 8]).astype(np.int64) + (k[1] - keys[li, 1]) * mesh.CELLS
        lp = np.empty(len(D), np.int64)
        for j in np.unique(li):
            on = li == j
            lp[on] = renumber[M.keys[j]][lpoly[on]]
        # which list: 0 landing in the takeoff's region, 1 in another region of the ADT, 2 in another ADT
        lr = np.empty(len(D), np.int64)
        for j in np.unique(li):
            on = li == j
            lr[on] = B.reg[j][lpoly[on]]
        where = np.where(li != ki, 2, np.where(B.reg[ki][poly] != lr, 1, 0))
        rows = np.stack([where, p, e, slot, cx - np.floor(tx).astype(np.int64), cz - np.floor(tz).astype(np.int64), lp], 1)
        # (sorted, by list; a row twice, the same drop to the same landing cell and polygon, once)
        rows = np.unique(rows, axis=0).reshape(-1, 7)
        rows = np.concatenate([rows[:, 1:], rows[:, :1]], 1)
        srows, slab = [], []
        for dr, i, j, lo, hi, q, nk, f, m in sorted(sides[k], key=lambda r: (r[0], r[3], renumber[k][r[1]])):
            srows.append((dr, renumber[k][i], (j - turn[i]) % A.count[i], lo, hi, renumber[nk][q]))
            slab.append(np.concatenate([B.labels[f:f + m], fl_s[f:f + m]], 1))
        srows = np.array(srows, np.int64).reshape(-1, 6)
        slab = np.concatenate(slab) if slab else np.zeros((0, 2 * K), np.uint16)
        g = cross[gat[ki]:gat[ki + 1]]
        grows = np.zeros((0, 5), np.int64)
        glab = np.zeros((0, 2 * K), np.uint16)
        if len(g):
            gp, ge = G[g, 1], G[g, 2]
            lk = G[g, 3]
            code = (keys[lk, 0] - k[0] + 1) * 3 + (keys[lk, 1] - k[1] + 1)
            lq = np.array([renumber[M.keys[x]][q] for x, q in zip(lk, G[g, 4])], np.int64)
            # (a group's backward labels are its landing polygon's: the group's less its arc; forward directly from fl_l)
            w = B.wD[g]
            grows = np.stack([renumber[k][gp], (ge - turn[gp]) % A.count[gp], code, lq, w], 1)
            gb_ = gl_b[g].astype(np.int64)
            gb_ = np.where(gb_ == bound.UNREACHED, bound.UNREACHED, gb_ - w[:, None]).astype(np.uint16)
            gf_ = fl_l[B.lnode[g]]
            gl_ = np.concatenate([gb_, gf_], 1)
            o = np.lexsort([grows[:, c] for c in (3, 2, 1, 0)])
            grows, glab = grows[o], gl_[o]
        ig = co_l[iat[ki]:iat[ki + 1]]
        ipolys = np.zeros(0, np.int64)
        ilab = np.zeros((0, K), np.uint16)
        if len(ig):
            lnodes = np.unique(B.lnode[ig])
            old_q = B.lpoly[lnodes] - M.offset[ki]
            new_q = renumber[k][old_q]
            o = np.argsort(new_q)
            ipolys = new_q[o]
            ilab = fl_l[lnodes[o]]
        body = tile_bytes(v, P, A.area[po] == mesh.A_WATER, A.base, rows, number[M.comp[M.offset[ki] + po]],
                          across(A, po, turn), B.reg[ki][po], (srows, slab), (grows, glab), (ipolys, ilab), K,
                          terrain[k])
        out[k] = chunked(body)
    keep = M.comp_drops
    head = {"reach": chunked(M.reach[used].astype(np.uint8).tobytes()),
            "drops": chunked(planes(number[keep[:, 0]], 4) + planes(number[keep[:, 1]], 4)),
            "components": int(used.sum()), "polygons": int(M.offset[-1]), "marks": K}
    if M.map_id is not None:
        head["places"] = fixed_contacts(M.map_id, out, head)
    return out, head


NAMES = {0: "the Eastern Kingdoms", 1: "Kalimdor", 2991: "Zephras Isle"}


def addon(map_id, part=None):
    return "WowCompanion_Walk%d" % map_id + ("" if part is None else "_%d" % part)


def toc(title, notes, needs, files):
    return "\n".join(["## Interface: 16001", "## Title: " + title, "## Notes: " + notes, "## Group: WowCompanion",
                      "## LoadOnDemand: 1", "## Dependencies: " + needs, "## Author: WoW Companion", ""] + files) + "\n"


def _places_lua(map_id, place_comps):
    if not place_comps:
        return ""
    entries = []
    for pid, (x, y, z, comps) in sorted(place_comps.items()):
        vals = [repr(x), repr(y), "false" if z is None else repr(z)] + [str(c) for c in comps]
        entries.append('["%s"]={%s}' % (pid, ",".join(vals)))
    return "WC.Travel.Maps[%d].places={%s}\n" % (map_id, ",".join(entries))


def dataset(raw_tiles):
    """Polygon numbers are local to a bake. Hash the ordered tile identities and contents."""
    digest = hashlib.sha256()
    for key, raw in raw_tiles:
        digest.update(bytes(key))
        digest.update(hashlib.sha256(raw).digest())
    return digest.hexdigest()


def checked_source(source):
    if len(source.encode("ascii")) > FILE:
        raise ValueError("map header exceeds 384 KiB")
    return source


def _contiguous_partition(lengths, count):
    """Exact minimum-max-load contiguous partition of `lengths` into `count` non-empty buckets."""
    n = len(lengths)
    if count <= 0 or count > n:
        raise ValueError(f"cannot partition {n} tiles into {count} parts")
    lo, hi = max(lengths), sum(lengths)
    while lo < hi:
        mid = (lo + hi) // 2
        used, acc = 1, 0
        for w in lengths:
            if acc and acc + w > mid:
                used += 1
                acc = w
            else:
                acc += w
        if used <= count:
            hi = mid
        else:
            lo = mid + 1
    # Reconstruct exactly `count` non-empty buckets keeping max load <= lo.
    buckets, cur, acc = [], [], 0
    for idx, w in enumerate(lengths):
        left_items = n - idx
        left_buckets = count - len(buckets)
        if cur and (acc + w > lo or left_items == left_buckets - 1):
            buckets.append(cur)
            cur, acc = [idx], w
        else:
            cur.append(idx)
            acc += w
    if cur:
        buckets.append(cur)
    assert len(buckets) == count
    return buckets


def sources(map_id, tiles, head, fixed_parts=None):
    """Partition complete ADTs in key order. Validate the entire family before replacing any files."""
    preamble = f"local T=WC.Travel.Maps[{map_id}].tiles\n"
    ordered = sorted(tiles.items())
    lines = [(tx, ty, f"T[{ty * 64 + tx}]={_lua_blob(s)}\n") for (tx, ty), s in ordered]
    which = np.zeros(4096, np.uint8)
    parts = []
    if fixed_parts is not None:
        lengths = [len(line.encode("ascii")) for _, _, line in lines]
        for pi, idxs in enumerate(_contiguous_partition(lengths, fixed_parts), 1):
            part = []
            for idx in idxs:
                tx, ty, line = lines[idx]
                part.append(line)
                which[ty * 64 + tx] = pi
            parts.append(part)
    else:
        part, size = [], len(preamble)
        for tx, ty, line in lines:
            length = len(line.encode("ascii"))
            if len(preamble) + length > FILE:
                raise ValueError(f"tile {tx},{ty} exceeds 384 KiB")
            if size + length > FILE:
                parts.append(part)
                part, size = [], len(preamble)
            if len(parts) >= 255:
                raise ValueError("more than 255 parts")
            part.append(line)
            which[ty * 64 + tx] = len(parts) + 1
            size += length
        if part:
            parts.append(part)
    fingerprint = dataset((key, read_blob(tiles[key])) for key in sorted(tiles))
    places_lua = _places_lua(map_id, head.get("places")) if isinstance(head.get("places"), dict) else (head.get("places_raw") or "")
    name = NAMES.get(map_id, "map %d" % map_id)
    main = addon(map_id)
    registry = f"WC.Travel.Maps[{map_id}]"
    out = {main: [(main + ".toc", toc("WoW Companion: walking maps, " + name,
                                      "Where one can walk, from the game client's own terrain, buildings and models (tools/nav), for finding the way and the Compendium. Loaded when this map is first asked about.",
                                      "WowCompanion, WowCompanion_Travel", ["Map.lua"])),
                  ("Map.lua", '%s=%s or {reach=%s,drops=%s,parts="%s",marks=%d,dataset="%s",tiles={}}\n%s' % (
                      registry, registry, _lua_blob(head["reach"]), _lua_blob(head["drops"]), text(which.tobytes()), head["marks"], fingerprint, places_lua))]}
    checked_source(out[main][1][1])
    for i, part in enumerate(parts, 1):
        out[addon(map_id, i)] = [(addon(map_id, i) + ".toc", toc("WoW Companion: walking maps, %s, part %d" % (name, i),
                                                                "A stretch of the walking maps of %s, loaded when a tile in it is first asked about." % name,
                                                                main, ["Tiles.lua"])),
                                 ("Tiles.lua", preamble + "".join(part))]
    return out


def _write_addons(map_id, root, out):
    for name in os.listdir(root):
        if name == addon(map_id) or name.startswith(addon(map_id) + "_"):
            for f in os.listdir(os.path.join(root, name)):
                os.remove(os.path.join(root, name, f))
            os.rmdir(os.path.join(root, name))
    total = 0
    for name, files in out.items():
        os.makedirs(os.path.join(root, name))
        for f, body in files:
            with open(os.path.join(root, name, f), "w", encoding="ascii", newline="\n") as fh:
                fh.write(body)
            total += len(body)
    return sorted(out), total


def write(map_id, root, M=None, B=None):
    tiles, head = pack(M or mesh.join(map_id), log=print, B=B)
    out = sources(map_id, tiles, head)
    names, total = _write_addons(map_id, root, out)
    return names, total, head, len(tiles)


def rechunk(map_id, root, chunk=CHUNK):
    """Re-chunk blobs (CHUNK) and re-split part addons (FILE) from already-packed Map.lua + Tiles.lua."""
    import luagame
    main_path = os.path.join(root, addon(map_id), "Map.lua")
    with open(main_path, "r", encoding="ascii") as fh:
        header = fh.readline()
    lua = luagame.runtime()
    lua.execute("WC = { Travel = { Maps = {} } }")
    lua.execute(header)
    m = lua.globals().WC.Travel.Maps[map_id]
    for name in sorted(os.listdir(root)):
        if name.startswith(addon(map_id) + "_"):
            with open(os.path.join(root, name, "Tiles.lua"), "r", encoding="ascii") as fh:
                lua.execute(fh.read())
    head = {"reach": chunked(read_blob(m.reach), chunk),
            "drops": chunked(read_blob(m.drops), chunk),
            "marks": int(m.marks)}
    tiles = {}
    for key, val in m.tiles.items():
        k = int(key)
        tiles[(k % 64, k // 64)] = chunked(read_blob(val), chunk)
    head["places"] = fixed_contacts(map_id, tiles, head)
    out = sources(map_id, tiles, head)
    names, total = _write_addons(map_id, root, out)
    return names, total, len(tiles)


def repack_places(map_id, root):
    """Update only Map.lua's places table from the already-packed tiles under root (no drop/bound recomputation)."""
    main_path = os.path.join(root, addon(map_id), "Map.lua")
    with open(main_path, "r", encoding="ascii") as fh:
        first_line = fh.readline()
    lua = places.walker(root)
    lua.execute(first_line)
    place_comps = places.contacts(lua, map_id)
    body = checked_source(first_line + _places_lua(map_id, place_comps))
    with open(main_path, "w", encoding="ascii", newline="\n") as fh:
        fh.write(body)
    return place_comps


if __name__ == "__main__":
    root = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "addon")
    if "--rechunk" in sys.argv:
        mid = int(sys.argv[1])
        names, total, n = rechunk(mid, root)
        print("%s: %d addons, %d ADTs, %.2f MB" % (names[0], len(names), n, total / 2 ** 20))
        sys.exit(0)
    if "--places" in sys.argv:
        mid = int(sys.argv[1])
        pc = repack_places(mid, root)
        empty = [k for k, v in sorted(pc.items()) if not v[3]]
        print("%s: %d travel places packed (%d off-mesh: %s)" % (addon(mid), len(pc), len(empty), ", ".join(empty)))
        sys.exit(0)
    if "--measure" in sys.argv:
        tiles, head = pack(mesh.join(int(sys.argv[1])))
        out = sources(int(sys.argv[1]), tiles, head)
        print("%d addons, %d ADTs, %.1f MB" % (len(out), len(tiles), sum(len(b) for fs in out.values() for _, b in fs) / 2 ** 20))
        sys.exit(0)
    names, total, head, n = write(int(sys.argv[1]), root)
    print("%s: %d addons, %d ADTs, %d polygons, %d components, %.1f MB (%.1f KB an ADT)" % (
        names[0], len(names), n, head["polygons"], head["components"], total / 2 ** 20, total / 1024.0 / max(n, 1)))
