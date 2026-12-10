"""Our walking mesh as data addons: one string an ADT, and the map's components.

    python -I tools/nav/pack.py <map id> [--measure]
        joins the baked ADTs (mesh.py) and writes addon/WowCompanion_Walk<map>/ (the map's part: reach, drops
        between components, which part holds each ADT) and addon/WowCompanion_Walk<map>_<n>/ (the ADTs, at most
        FILE, 1 MB, a part), all load on demand, read by addon/WowCompanion_Travel/Walk.lua (a part when an ADT in it is first
        asked), and prints what they weigh; --measure prints what they would weigh and writes nothing. Each
        addon needs WowCompanion_Travel and is in the WowCompanion group.

    tile_bytes(v, P, water, base, drops, comps, nei) -> an ADT's bytes before compression; read back whole by unpack_tile here, and in
    game by Walk.lua alone (tools/test_walkmaps.py holds each to what was packed)

An ADT's bytes (little endian; "planes": a field of n values w bytes wide written as its w byte planes, low first,
which zlib does well on). Vertices are ordered along a Morton curve of (vx, vz), each polygon begins at its least
vertex (its winding kept), polygons ordered by that vertex, then by their others: nearby things have nearby numbers.
    nv, np    uint16 each: vertices, polygons
    nd        uint32: drops
    nc        uint16: components
    base      int32: the ADT's base height, voxels (bake.CH): a vertex is (base + vy) * CH yards high
    verts     vx, vz, vy (mesh.py's frame), each n x uint16 as planes, each the difference from the vertex before
              (mod 65536; the first from 0)
    kinds     np x uint8: the vertex count less 3 (bits 0-1), 4 when the polygon is water swum
    first     np x uint16 as planes: the polygon's first vertex, the difference from the polygon before's
    others    the polygons' other vertices in order, each as uint16 planes, the difference from its own first
    comp      np x uint16 as planes: the polygon's component, an index into
    comps     nc x uint32 as planes: the map's component numbers
    drops     sorted by takeoff polygon, edge, slot: the takeoff polygon (nd x uint16 as planes, the difference from
              the drop before's), edge (uint8: from the polygon's vertex `edge` to the next), slot (uint8: the takeoff
              is the middle of piece `slot` of the edge cut into ceil(its length in cells * 2 / SPACING cells)
              pieces of equal length), the landing cell's offset from the takeoff's cell (int16 as planes along vx, then
              along vz; the cells floor() of the takeoff point), the landing's polygon in the ADT holding that cell
              (uint16 as planes). The landing point is the middle of that cell.
    joins     the edges mesh.py's nei (Recast's and the weld's) joins otherwise than the shared-vertex rule (paired():
              edge a -> c of a polygon is across the first edge c -> a by polygon and edge): k rows, k from the bytes
              left (6 a row), as planes: polygon (uint16), edge (uint8), the polygon across + 1 (uint16, 0 none),
              its edge (uint8)
So the neighbours are mesh.py's exactly: Walk.lua applies the rule, then the rows. The seams to the next ADTs (mesh.py's
rule) and where a point is (which polygons hold it) are not packed: Walk.lua finds them when it reads an ADT.
The map's part: reach (a byte a component: 2 walked to from a fixed place, 1 by a drop only, 0 not), drops (pairs
of uint32 as planes: a component a drop leaves, the one it lands in) and parts (a byte an ADT, 64 x ty + tx, its
part, 0 none), each zlib then base64. Strings are zlib (C_EncodingUtil.DecompressString's) in base64
(DecodeBase64's).
"""
import base64
import math
import os
import sys
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mesh  # noqa: E402  (imports guard)
import numpy as np  # noqa: E402

# bytes of strings a part's Lua file at most (an ADT larger alone in its own): a part's load cannot be cut, and begins a
# frame of its own (Walk.lua), so it is held under the 8 ms a frame's slice asks: a 2.07 MB part took 9.6 ms to load
# alone and 12.1 ms in a walk's heap (lupa's Lua 5.1, tools/test_walk.py 14's frames, 2026-12-10); 1 MB about 6
FILE = 1 << 20


def planes(a, width):
    b = np.ascontiguousarray(np.asarray(a).astype("<u%d" % width)).view(np.uint8).reshape(-1, width)
    return b"".join(b[:, k].tobytes() for k in range(width))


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


def tile_bytes(v, P, water, base, drops, comps, nei):
    """An ADT's bytes: v (n,3) and P (m, NVP) as order() gives them, water (m bool), base (voxels), drops (rows:
    takeoff polygon, edge, slot, dx, dz, landing polygon; in order), comps (m) the map's component numbers, nei (m,
    NVP, 2: the polygon across each edge and its edge there, -1 none) in order()'s numbers."""
    count = (P >= 0).sum(1)
    if len(v) > 65535 or len(P) > 65535:
        raise ValueError("more than 65535 vertices or polygons in an ADT")
    cu, local = np.unique(comps, return_inverse=True)
    kinds = (count - 3) | np.where(water, 4, 0)
    first = P[:, 0]
    others = [P[i, 1:count[i]] - P[i, 0] for i in range(len(P))]
    others = np.concatenate(others) if len(others) else np.zeros(0, np.int64)
    d = drops
    parts = [np.array([len(v), len(P)], "<u2").tobytes(), np.array([len(d)], "<u4").tobytes(),
             np.array([len(cu)], "<u2").tobytes(), np.array([base], "<i4").tobytes()]
    for c in (0, 2, 1):
        parts.append(planes(np.diff(v[:, c], prepend=0) & 0xFFFF, 2))
    parts += [kinds.astype(np.uint8).tobytes(), planes(np.diff(first, prepend=0) & 0xFFFF, 2), planes(others & 0xFFFF, 2),
              planes(local, 2), planes(cu, 4)]
    if len(d):
        parts += [planes(np.diff(d[:, 0], prepend=0) & 0xFFFF, 2), d[:, 1].astype(np.uint8).tobytes(),
                  d[:, 2].astype(np.uint8).tobytes(), planes(d[:, 3] & 0xFFFF, 2), planes(d[:, 4] & 0xFFFF, 2),
                  planes(d[:, 5], 2)]
    # the edges mesh.py joins otherwise than the shared-vertex rule does (the weld's, and Recast's few others)
    p, j = np.nonzero(np.any(nei != paired(P), 2))
    parts += [planes(p, 2), j.astype(np.uint8).tobytes(), planes(nei[p, j, 0] + 1, 2), (nei[p, j, 1] & 0xFF).astype(np.uint8).tobytes()]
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


def unpack_tile(b):
    """An ADT's bytes read back: dict(verts (n,3: vx, vy, vz), poly (m, NVP; -1 past), water (m bool), comps (m: the
    map's numbers), base, drops (rows: polygon, edge, slot, dx, dz, landing polygon), nei (m, NVP, 2))."""
    nv, npl = np.frombuffer(b, "<u2", 2, 0)
    nd = int(np.frombuffer(b, "<u4", 1, 4)[0])
    nc = int(np.frombuffer(b, "<u2", 1, 8)[0])
    base = int(np.frombuffer(b, "<i4", 1, 10)[0])
    at = 14

    def take(count, width=1):
        nonlocal at
        out = sum(np.frombuffer(b, np.uint8, count, at + k * count).astype(np.int64) << (8 * k) for k in range(width))
        at += width * count
        return np.asarray(out, np.int64)

    vx, vz, vy = (np.cumsum(take(int(nv), 2)) & 0xFFFF for _ in range(3))
    kinds = take(int(npl))
    count = (kinds & 3) + 3
    first = np.cumsum(take(int(npl), 2)) & 0xFFFF
    others = take(int((count - 1).sum()), 2)
    P = np.full((int(npl), mesh.NVP), -1, np.int64)
    k = 0
    for i in range(int(npl)):
        P[i, 0] = first[i]
        P[i, 1:count[i]] = (first[i] + others[k:k + count[i] - 1]) & 0xFFFF
        k += count[i] - 1
    local = take(int(npl), 2)
    cu = take(nc, 4)
    drops = np.zeros((0, 6), np.int64)
    if nd:
        poly = np.cumsum(take(nd, 2)) & 0xFFFF
        edge, slot, dx, dz = take(nd), take(nd), take(nd, 2), take(nd, 2)
        dx, dz = np.where(dx >= 32768, dx - 65536, dx), np.where(dz >= 32768, dz - 65536, dz)
        drops = np.stack([poly, edge, slot, dx, dz, take(nd, 2)], 1)
    nei = paired(P)
    k = (len(b) - at) // 6
    p, j, q, r = take(k, 2), take(k), take(k, 2) - 1, take(k)
    nei[p, j] = np.stack([q, np.where(q < 0, -1, r)], 1)
    if at != len(b):
        raise ValueError("an ADT's bytes are not the shape its counts say")
    return dict(verts=np.stack([vx, vy, vz], 1), poly=P, water=(kinds & 4) > 0, comps=cu[local], base=base, drops=drops,
                nei=nei)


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


def pack(M):
    """The mesh as strings: ({(tx, ty): an ADT's}, the map's part)."""
    used = np.zeros(len(M.reach), bool)
    used[M.comp] = True
    number = np.cumsum(used) - 1
    ordered = {k: order(M.adts[k]) for k in M.keys if M.adts[k].m}
    renumber = {}
    for k, (_, _, po, _) in ordered.items():
        renumber[k] = np.empty(len(po), np.int64)
        renumber[k][po] = np.arange(len(po))
    # the drops by takeoff ADT once, each ADT's a slice
    d = M.drops[np.argsort(M.drops[:, 0], kind="stable")]
    at = np.searchsorted(d[:, 0], np.arange(len(M.keys) + 1))
    keys = np.array(M.keys, np.int64).reshape(-1, 2)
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
        rows = np.stack([p, e, slot, cx - np.floor(tx).astype(np.int64), cz - np.floor(tz).astype(np.int64), lp], 1)
        # (sorted; a row twice, the same drop to the same landing cell and polygon, once)
        rows = np.unique(rows, axis=0).reshape(-1, 6)
        out[k] = text(tile_bytes(v, P, A.area[po] == mesh.A_WATER, A.base, rows,
                                 number[M.comp[M.offset[ki] + po]], across(A, po, turn)))
    keep = M.comp_drops
    head = {"reach": text(M.reach[used].astype(np.uint8).tobytes()),
            "drops": text(planes(number[keep[:, 0]], 4) + planes(number[keep[:, 1]], 4)),
            "components": int(used.sum()), "polygons": int(M.offset[-1])}
    return out, head


NAMES = {0: "the Eastern Kingdoms", 1: "Kalimdor"}


def addon(map_id, part=None):
    return "WowCompanion_Walk%d" % map_id + ("" if part is None else "_%d" % part)


def toc(title, notes, needs, files):
    return "\n".join(["## Interface: 16001", "## Title: " + title, "## Notes: " + notes, "## Group: WowCompanion",
                      "## LoadOnDemand: 1", "## Dependencies: " + needs, "## Author: WoW Companion", ""] + files) + "\n"


def sources(map_id, tiles, head):
    """The addons: {addon name: [(file name, text)]}: the map's (its reach, drops and which part holds each ADT)
    and its parts (the ADTs, about FILE bytes each), each loaded on demand by Travel's Walk.lua: the map's when the
    map is first asked about, a part (into the map's table) when an ADT in it is."""
    parts, part, size = [], [], 0
    which = np.zeros(4096, np.uint8)
    for (tx, ty), s in sorted(tiles.items()):
        if part and size + len(s) > FILE:
            parts.append(part)
            part, size = [], 0
        part.append('T[%d]="%s"\n' % (ty * 64 + tx, s))
        which[ty * 64 + tx] = len(parts) + 1
        size += len(s)
    if part:
        parts.append(part)
    if len(parts) > 255:
        raise ValueError("more than 255 parts")
    name = NAMES.get(map_id, "map %d" % map_id)
    main = addon(map_id)
    out = {main: [(main + ".toc", toc("WoW Companion: walking maps, " + name,
                                      "Where one can walk, from the game client's own terrain, buildings and models (tools/nav), for finding the way and the Compendium. Loaded when this map is first asked about.",
                                      "WowCompanion, WowCompanion_Travel", ["Map.lua"])),
                  ("Map.lua", 'WC.Travel.Maps[%d]={reach="%s",drops="%s",parts="%s",tiles={}}\n' % (
                      map_id, head["reach"], head["drops"], text(which.tobytes())))]}
    for i, part in enumerate(parts, 1):
        out[addon(map_id, i)] = [(addon(map_id, i) + ".toc", toc("WoW Companion: walking maps, %s, part %d" % (name, i),
                                                                "A stretch of the walking maps of %s, loaded when a tile in it is first asked about." % name,
                                                                "WowCompanion, WowCompanion_Travel", ["Tiles.lua"])),
                                 ("Tiles.lua", "local T=WC.Travel.Maps[%d].tiles\n" % map_id + "".join(part))]
    return out


def write(map_id, root, M=None):
    tiles, head = pack(M or mesh.join(map_id))
    out = sources(map_id, tiles, head)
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
    return sorted(out), total, head, len(tiles)


if __name__ == "__main__":
    root = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "addon")
    if "--measure" in sys.argv:
        tiles, head = pack(mesh.join(int(sys.argv[1])))
        out = sources(int(sys.argv[1]), tiles, head)
        print("%d addons, %d ADTs, %.1f MB" % (len(out), len(tiles), sum(len(b) for fs in out.values() for _, b in fs) / 2 ** 20))
        sys.exit(0)
    names, total, head, n = write(int(sys.argv[1]), root)
    print("%s: %d addons, %d ADTs, %d polygons, %d components, %.1f MB (%.1f KB an ADT)" % (
        names[0], len(names), n, head["polygons"], head["components"], total / 2 ** 20, total / 1024.0 / max(n, 1)))
