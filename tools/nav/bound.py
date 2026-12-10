"""The walk's lower bound: a relaxed graph of a joined mesh (mesh.py) and its landmarks' distances, what pack.py
packs with each ADT and Walk.lua's estimate reads (docs/proposals/navmesh.md, "The bound").

    labels(M, K) -> Bound: the regions, the seam points' and drop groups' distances to K landmarks

Regions. An ADT's polygons fall into regions: the strongly connected components of its own edges (both ways) and its
own drops (one way). Inside a region every way between two of its points is at least the straight line between them.

The relaxed graph. Its nodes: every seam crossing point (Walk.lua's: an overlap's ceil(its yards / CROSS) points, at the
middles of its equal pieces), a node a landing polygon (the box of the polygon widened by mesh.LAND_REACH cells, where
every landing on it lies), and a drop group: the drops off one edge of a polygon (the edge's box) to one landing
polygon of another region. Its arcs, each weighed in whole yards rounded down: from each entry of a region (its seam
points, the landing polygons in it) to each exit (its seam points, its drop groups) the least distance between their
boxes; from a drop group to its landing polygon the least distance between their boxes. Every way on the mesh maps to a
way here no longer, so a distance here is a lower bound on the walk's yards, whatever the speeds (seconds at least
yards over the faster speed).

Landmarks (Goldberg & Harrelson's ALT, SODA 2005, its "avoid" selection; their potentials stay feasible taken as max
and min, their Lemma 2.1): K seam points of one strongly connected part, each chosen from a shortest-path tree by
maximizing the accumulated ALT-gap subtree weight while avoiding subtrees that already hold a landmark. Both backward
distances d(u, L) (for seam points and drop groups) and forward distances d(L, u) (for seam points and landing
polygons) are kept (yards, uint16; UNREACHED where none). Walk.lua bounds the goal's distances to each landmark from
its region's exits and from each landmark from its region's entries (the compressed differential heuristic's bounds
table, Goldenberg et al. 2011), and a point's estimate as the least, over the exits of its region, of the way to the
exit plus the exit's (the portal heuristic, Goldenberg et al. 2010).
"""
import heapq
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mesh  # noqa: E402  (imports guard)
import numpy as np  # noqa: E402
from scipy.sparse import coo_matrix  # noqa: E402
from scipy.sparse.csgraph import connected_components  # noqa: E402

CS, CELLS, NVP = mesh.CS, mesh.CELLS, mesh.NVP
CROSS = 8.0  # yards: Walk.lua's crossing points on a portal
UNREACHED = 65535  # a label that reaches no landmark (more yards than any map has)


def regions(M):
    """Per ADT (M.keys order) its polygons' regions (old numbers) and their count; the global region of each global
    polygon."""
    D = M.drops
    ki, li = D[:, 0].astype(np.int64), D[:, 5].astype(np.int64)
    own = np.flatnonzero(ki == li)
    order = own[np.argsort(ki[own], kind="stable")]
    at = np.searchsorted(ki[order], np.arange(len(M.keys) + 1))
    out, base = [], [0]
    for x, k in enumerate(M.keys):
        A = M.adts[k]
        if not A.m:
            out.append(np.zeros(0, np.int64))
            base.append(base[-1])
            continue
        i, j = np.nonzero(A.nei >= 0)
        s = order[at[x]:at[x + 1]]
        r = np.concatenate([i, D[s, 1].astype(np.int64)])
        c = np.concatenate([A.nei[i, j], D[s, 6].astype(np.int64)])
        n, lab = connected_components(coo_matrix((np.ones(len(r)), (r, c)), shape=(A.m, A.m)), directed=True,
                                      connection="strong")
        out.append(lab.astype(np.int64))
        base.append(base[-1] + n)
    return out, np.array(base, np.int64), np.concatenate(out) + np.repeat(np.array(base[:-1]), [M.adts[k].m for k in M.keys])


def gcell(k):
    """An ADT's least global cell: (along world x, along world y)."""
    return (63 - k[1]) * CELLS, (63 - k[0]) * CELLS


def crossings(lo, hi):
    """How many crossing points an overlap of columns lo..hi has (Walk.lua's crossings())."""
    return max(1, math.ceil((hi - lo) * CS / CROSS))


class Bound:
    """seams {(k, ax): [first point of each of seam()'s rows]}, ns, nl, nd; groups (D rows: takeoff ADT index,
    polygon, edge, landing ADT index, polygon: old numbers), lpoly (global polygon of each landing node), lnode (landing
    node index of each drop group), labels ((ns + nd) x K uint16: backward d(u, L) for seam points then drop groups),
    flabels ((ns + nl) x K uint16: forward d(L, u) for seam points then landing polygons), K."""


def graph(M, log=print):
    """The relaxed graph: (Bound with its nodes, arrays for distances())."""
    B = Bound()
    reg, base, greg = regions(M)
    B.reg = reg
    nreg = int(base[-1])
    # seam points: global cells, their two regions
    px, py, r1, r2, sp = [], [], [], [], []
    B.seams = {}
    for x, k in enumerate(M.keys):
        gx, gy = gcell(k)
        for ax, nk in ((0, (k[0] - 1, k[1])), (1, (k[0], k[1] - 1))):
            rows = M.seams.get((k, ax))
            if not rows:
                continue
            firsts = []
            for i, j, q, r, lo, hi in rows:
                firsts.append(len(px))
                m = crossings(lo, hi)
                for c in range(m):
                    col = lo + (hi - lo) * (c + 0.5) / m
                    px.append(gx + col if ax == 0 else gx + CELLS)
                    py.append(gy + CELLS if ax == 0 else gy + col)
                    r1.append(base[x] + reg[x][i])
                    sp.append(M.offset[x] + i)
                    r2.append(base[M.index[nk]] + reg[M.index[nk]][q])
            B.seams[k, ax] = firsts
    ns = len(px)
    # drop groups: drops between regions, by takeoff polygon, edge and landing polygon
    D = M.drops
    ki, poly, edge, li, lp = (D[:, c].astype(np.int64) for c in (0, 1, 2, 5, 6))
    gt, gl = M.offset[ki] + poly, M.offset[li] + lp
    keep = np.flatnonzero(greg[gt] != greg[gl])
    key = np.unique((gt[keep] * NVP + edge[keep]) * (M.offset[-1] + 1) + gl[keep])
    del gt, gl, keep
    gte, ggl = key // (M.offset[-1] + 1), key % (M.offset[-1] + 1)
    gtp, ged = gte // NVP, gte % NVP
    tk = np.searchsorted(M.offset, gtp, "right") - 1
    lk = np.searchsorted(M.offset, ggl, "right") - 1
    B.groups = np.stack([tk, gtp - M.offset[tk], ged, lk, ggl - M.offset[lk]], 1)
    nd = len(key)
    # boxes (global cells: x0, y0, x1, y1 along world x, y): a drop group's its edge's, a landing polygon's widened
    seg = np.zeros((nd, 4))
    lbox = np.zeros((nd, 4))
    for x in np.unique(tk):
        k = M.keys[x]
        A = M.adts[k]
        gx, gy = gcell(k)
        s = np.flatnonzero(tk == x)
        p, e = B.groups[s, 1], B.groups[s, 2]
        a, c = A.verts[A.poly[p, e]], A.verts[A.poly[p, (e + 1) % A.count[p]]]
        seg[s] = np.stack([gx + np.minimum(a[:, 2], c[:, 2]), gy + np.minimum(a[:, 0], c[:, 0]),
                           gx + np.maximum(a[:, 2], c[:, 2]), gy + np.maximum(a[:, 0], c[:, 0])], 1)
    for x in np.unique(lk):
        k = M.keys[x]
        A = M.adts[k]
        gx, gy = gcell(k)
        s = np.flatnonzero(lk == x)
        q = B.groups[s, 4]
        lbox[s] = np.stack([gx + A.lo[q, 2] - mesh.LAND_REACH, gy + A.lo[q, 0] - mesh.LAND_REACH,
                            gx + A.hi[q, 2] + mesh.LAND_REACH, gy + A.hi[q, 0] + mesh.LAND_REACH], 1)
    lpoly, lnode = np.unique(ggl, return_inverse=True)
    nl = len(lpoly)
    land = np.zeros((nl, 4))
    land[lnode] = lbox
    wD = np.floor(boxdist(seg, land[lnode]) * CS).astype(np.int64)
    log("%d regions, %d seam points, %d drop groups, %d landing polygons" % (nreg, ns, nd, nl))
    # nodes: seam points [0, ns), landing polygons [ns, ns + nl), drop groups [ns + nl, ns + nl + nd)
    pts = np.stack([px, py, px, py], 1) if ns else np.zeros((0, 4))
    box = np.concatenate([pts, land, seg])
    r1, r2 = np.array(r1, np.int64), np.array(r2, np.int64)
    sid = np.arange(ns)
    # a region's entries: its seam points and landing polygons; its exits: its seam points and drop groups
    ent_r = np.concatenate([r1, r2, greg[lpoly]])
    ent_n = np.concatenate([sid, sid, ns + np.arange(nl)])
    ext_r = np.concatenate([r1, r2, greg[M.offset[tk] + B.groups[:, 1]]])
    ext_n = np.concatenate([sid, sid, ns + nl + np.arange(nd)])
    G = dict(ns=ns, nl=nl, nd=nd, box=box, wD=wD, dl=ns + lnode,
             entries=csr(ent_r, ent_n, nreg), exits=csr(ext_r, ext_n, nreg), exitreg=csr(ext_n, ext_r, ns + nl + nd),
             region=greg, poly=np.array(sp, np.int64), entryreg=csr(ent_n, ent_r, ns + nl + nd))
    # a landing polygon's drop groups (the arcs into it)
    G["into"] = csr(lnode, ns + nl + np.arange(nd), nl)
    pairs = np.bincount(ent_r, minlength=nreg) * np.bincount(ext_r, minlength=nreg)
    log("entry x exit pairs %d" % pairs.sum())
    B.ns, B.nl, B.nd = ns, nl, nd
    B.lpoly, B.lnode = lpoly, lnode
    return B, G


def csr(rows, cols, n):
    o = np.argsort(rows, kind="stable")
    return np.searchsorted(rows[o], np.arange(n + 1)), cols[o]


def gather(at, rows):
    """The positions of rows' entries in a CSR whose row starts are at, in order."""
    cnt = at[rows + 1] - at[rows]
    first = np.repeat(at[rows] - np.r_[0, np.cumsum(cnt)[:-1]], cnt)
    return first + np.arange(int(cnt.sum()))


def boxdist(a, b):
    dx = np.maximum(0, np.maximum(b[..., 0] - a[..., 2], a[..., 0] - b[..., 2]))
    dy = np.maximum(0, np.maximum(b[..., 1] - a[..., 3], a[..., 1] - b[..., 3]))
    return np.sqrt(dx * dx + dy * dy)


def distances(G, target, start=0, back=True):
    """Every node's distance to the nodes target (back) or from them (yards, whole: the arcs' rounded down; UNREACHED
    where none), each target begun at its start. Dial's buckets, a bucket's nodes settled at once: back, from a settled
    exit to every entry of its regions and from a settled landing polygon to the drop groups into it; forward, from a
    settled entry to every exit of its regions and from a settled drop group to its landing polygon."""
    n = G["ns"] + G["nl"] + G["nd"]
    INF = np.iinfo(np.int64).max
    d = np.full(n, INF, np.int64)
    done = np.zeros(n, bool)
    box, ns, nl, wD, dl = G["box"], G["ns"], G["nl"], G["wD"], G["dl"]
    if back:
        (fat, freg), (tat, tos), (oat, one) = G["exitreg"], G["entries"], G["into"]
    else:
        (fat, freg), (tat, tos) = G["entryreg"], G["exits"]
    target = np.atleast_1d(target)
    np.minimum.at(d, target, np.broadcast_to(np.atleast_1d(start), target.shape))
    buckets, keys = {}, []
    for val in np.unique(d[target]).tolist():
        buckets[val] = [target[d[target] == val]]
        heapq.heappush(keys, val)
    while keys:
        v = heapq.heappop(keys)
        while buckets.get(v):
            S = np.unique(np.concatenate(buckets.pop(v)))
            S = S[(d[S] == v) & ~done[S]]
            done[S] = True
            if not len(S):
                continue
            cand_n, cand_d = [], []
            # back: exits settled, their regions' entries; forward: entries settled, their regions' exits
            X = S[(S < ns) | (S >= ns + nl)] if back else S[S < ns + nl]
            if len(X):
                xs = np.repeat(X, fat[X + 1] - fat[X])
                rs = freg[gather(fat, X)]
                xx = np.repeat(xs, tat[rs + 1] - tat[rs])
                ee = tos[gather(tat, rs)]
                live = ~done[ee]
                xx, ee = xx[live], ee[live]
                cand_n.append(ee)
                cand_d.append(v + np.floor(boxdist(box[ee], box[xx]) * CS).astype(np.int64))
            # back: landing polygons settled, the drop groups into them; forward: drop groups, their landing polygons
            if back:
                L = S[(S >= ns) & (S < ns + nl)] - ns
                gg = one[gather(oat, L)] if len(L) else L
                if len(gg):
                    cand_n.append(gg)
                    cand_d.append(v + wD[gg - ns - nl])
            else:
                Dg = S[S >= ns + nl]
                if len(Dg):
                    cand_n.append(dl[Dg - ns - nl])
                    cand_d.append(v + wD[Dg - ns - nl])
            if not cand_n:
                continue
            cn, cd = np.concatenate(cand_n), np.concatenate(cand_d)
            better = cd < d[cn]
            cn, cd = cn[better], cd[better]
            if not len(cn):
                continue
            np.minimum.at(d, cn, cd)
            cn = np.unique(cn)
            for val in np.unique(d[cn]).tolist():
                if val not in buckets:
                    buckets[val] = []
                    heapq.heappush(keys, val)
                buckets[val].append(cn[d[cn] == val])
    d[d == INF] = UNREACHED
    if (d[d != UNREACHED] >= UNREACHED).any():
        raise ValueError("a distance of %d yards or more" % UNREACHED)
    return d


def _tree(G, root):
    """Forward shortest-path tree from root on G: (distances uint16, parent node int64, -1 for root/unreached)."""
    n = G["ns"] + G["nl"] + G["nd"]
    INF = np.iinfo(np.int64).max
    d = np.full(n, INF, np.int64)
    par = np.full(n, -1, np.int64)
    done = np.zeros(n, bool)
    box, ns, nl, wD, dl = G["box"], G["ns"], G["nl"], G["wD"], G["dl"]
    (fat, freg), (tat, tos) = G["entryreg"], G["exits"]
    d[root] = 0
    buckets, keys = {0: [np.array([root], np.int64)]}, [0]
    while keys:
        v = heapq.heappop(keys)
        while buckets.get(v):
            S = np.unique(np.concatenate(buckets.pop(v)))
            S = S[(d[S] == v) & ~done[S]]
            done[S] = True
            if not len(S):
                continue
            cand_n, cand_d, cand_p = [], [], []
            X = S[S < ns + nl]
            if len(X):
                xs = np.repeat(X, fat[X + 1] - fat[X])
                rs = freg[gather(fat, X)]
                xx = np.repeat(xs, tat[rs + 1] - tat[rs])
                ee = tos[gather(tat, rs)]
                live = ~done[ee]
                xx, ee = xx[live], ee[live]
                cand_n.append(ee)
                cand_d.append(v + np.floor(boxdist(box[ee], box[xx]) * CS).astype(np.int64))
                cand_p.append(xx)
            Dg = S[S >= ns + nl]
            if len(Dg):
                cand_n.append(dl[Dg - ns - nl])
                cand_d.append(v + wD[Dg - ns - nl])
                cand_p.append(Dg)
            if not cand_n:
                continue
            cn, cd, cp = np.concatenate(cand_n), np.concatenate(cand_d), np.concatenate(cand_p)
            better = cd < d[cn]
            cn, cd, cp = cn[better], cd[better], cp[better]
            if not len(cn):
                continue
            o = np.lexsort((cd, cn))
            cn, cd, cp = cn[o], cd[o], cp[o]
            first = np.r_[True, cn[1:] != cn[:-1]]
            cn, cd, cp = cn[first], cd[first], cp[first]
            d[cn], par[cn] = cd, cp
            for val in np.unique(cd).tolist():
                if val not in buckets:
                    buckets[val] = []
                    heapq.heappush(keys, val)
                buckets[val].append(cn[cd == val])
    d[d == INF] = UNREACHED
    return d.astype(np.uint16), par


def labels(M, K, log=print):
    """The Bound of M with K two-direction landmarks selected by Goldberg & Harrelson's avoid (SODA 2005):
    B.labels ((ns + nd) x K: backward d(u, L) for seam points then drop groups), B.flabels ((ns + nl) x K: forward
    d(L, u) for seam points then landing polygons), B.marks (the landmarks' seam points), B.wD (each drop group's arc
    to its landing polygon)."""
    B, G = graph(M, log)
    ns, nl, nd = B.ns, B.nl, B.nd
    n_all = ns + nl + nd
    keep_b = np.r_[np.arange(ns), ns + nl + np.arange(nd)]
    keep_f = np.arange(ns + nl)
    B.labels = np.full((len(keep_b), K), UNREACHED, np.uint16)
    B.flabels = np.full((len(keep_f), K), UNREACHED, np.uint16)
    B.wD = G["wD"]
    B.marks = []
    if not ns or not K:
        return B
    big = np.argmax(np.bincount(M.comp))
    seed = int(np.flatnonzero(M.comp[G["poly"]] == big)[0]) if (M.comp[G["poly"]] == big).any() else 0
    scc_mask = (distances(G, seed, back=True)[:ns] < UNREACHED) & (distances(G, seed, back=False)[:ns] < UNREACHED)
    scc_nodes = np.flatnonzero(scc_mask)
    if not len(scc_nodes):
        return B
    rng = np.random.default_rng(1)
    backs, fwds = [], []
    is_mark = np.zeros(n_all, bool)
    for k in range(K):
        r = int(rng.choice(scc_nodes))
        dt, par = _tree(G, r)
        reach = dt < UNREACHED
        w = np.zeros(n_all, dtype=np.float64)
        if k == 0:
            w[reach] = dt[reach].astype(np.float64)
        else:
            h = np.zeros(n_all, dtype=np.float64)
            for bi, fi in zip(backs, fwds):
                if bi[r] < UNREACHED:
                    vb = bi < UNREACHED
                    h = np.maximum(h, np.where(vb, float(bi[r]) - bi.astype(np.float64), 0.0))
                if fi[r] < UNREACHED:
                    vf = fi < UNREACHED
                    h = np.maximum(h, np.where(vf, fi.astype(np.float64) - float(fi[r]), 0.0))
            w[reach] = np.maximum(0.0, dt[reach].astype(np.float64) - h[reach])
        valid = (par >= 0) & reach
        kp, kc = par[valid], np.flatnonzero(valid)
        o = np.argsort(kp, kind="stable")
        kp, kc = kp[o], kc[o]
        cat = np.searchsorted(kp, np.arange(n_all + 1))
        q = np.empty(int(reach.sum()), np.int64)
        q[0] = r
        head, tail = 0, 1
        while head < tail:
            u = q[head]
            head += 1
            c0, c1 = cat[u], cat[u + 1]
            if c1 > c0:
                q[tail:tail + (c1 - c0)] = kc[c0:c1]
                tail += c1 - c0
        size = w.copy()
        has_m = is_mark.copy()
        has_scc = np.zeros(n_all, bool)
        has_scc[:ns] = scc_mask & ~is_mark[:ns]
        for idx in range(tail - 1, -1, -1):
            u = q[idx]
            if has_m[u]:
                size[u] = 0.0
                has_scc[u] = False
            p = par[u]
            if p >= 0:
                if has_m[u]:
                    has_m[p] = True
                else:
                    size[p] += size[u]
                if has_scc[u]:
                    has_scc[p] = True
        cand = np.flatnonzero(has_scc & (size > 0))
        if not len(cand):
            cand = np.flatnonzero(has_scc)
        if not len(cand):
            break
        u = int(cand[np.argmax(size[cand])])
        best = u if (u < ns and scc_mask[u] and not is_mark[u]) else -1
        while True:
            c0, c1 = cat[u], cat[u + 1]
            if c0 == c1:
                break
            ch = kc[c0:c1]
            ch = ch[has_scc[ch]]
            if not len(ch):
                break
            u = int(ch[np.argmax(size[ch])])
            if u < ns and scc_mask[u] and not is_mark[u]:
                best = u
        if best < 0:
            break
        B.marks.append(best)
        is_mark[best] = True
        b_arr = distances(G, best, back=True).astype(np.uint16)
        f_arr = distances(G, best, back=False).astype(np.uint16)
        backs.append(b_arr)
        fwds.append(f_arr)
        B.labels[:, k] = b_arr[keep_b]
        B.flabels[:, k] = f_arr[keep_f]
        log("landmark %d: seam point %d, %d reach it, %d reached" % (
            k, best, int((b_arr[:ns] < UNREACHED).sum()), int((f_arr[:ns] < UNREACHED).sum())))
    return B
