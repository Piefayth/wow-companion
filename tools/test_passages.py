"""Check each surveyed opening as a continuous swept body, not just a line of sample points.

    python -I tools/guard.py tools/test_passages.py
"""
import math
import numpy as np
import plan_replay
from test_walkmaps import bake, TILE


def clip(points, distance):
    out = []
    for a, b in zip(points, points[1:] + points[:1]):
        u, v = distance(a), distance(b)
        if u >= 0:
            out.append(a)
        if (u < 0) != (v < 0):
            out.append(a + (b-a) * (u/(u-v)))
    return out


def area(points):
    if not points:
        return 0
    a = np.array(points)[:, :2]
    return abs(np.linalg.det(np.stack((a[1:-1]-a[0], a[2:]-a[0]), axis=1)).sum()) / 2


def check(link):
    a, b = link.stops[1], link.stops[2]
    assert a.c == b.c and a.z == b.z
    s, e = np.array([a.x, a.y]), np.array([b.x, b.y])
    length = np.linalg.norm(e-s)
    u = (e-s)/length
    basis = np.array([u, [-u[1], u[0]]])
    # Includes a full body radius at each end and across the whole steerable strip.
    r = bake.RADIUS + link.halfWidth
    bounds = [(-r, length+r), (-r, r)]
    box = [np.array([x,y]) for x,y in [(-r,-r),(length+r,-r),(length+r,r),(-r,r)]]
    world = s + np.array(box) @ basis
    (ty, tx) = 31 - np.floor(world[0]/TILE).astype(int)
    assert np.all(31-np.floor(world/TILE) == (ty,tx))
    T, A = bake.inputs(int(a.c),int(tx),int(ty))[:2]
    mask = (T.min(1) <= [*world.max(0), a.z+bake.HEIGHT+bake.CH]).all(1) & (T.max(1) >= [*world.min(0), a.z-bake.CH]).all(1)
    uncovered = [box]
    heights = []
    for t, kind in zip(T[mask], A[mask]):
        t[:, :2] = (t[:, :2]-s) @ basis.T
        part = list(t)
        for i,(lo,hi) in enumerate(bounds):
            part = clip(clip(part,lambda p:p[i]-lo),lambda p:hi-p[i])
        if not part:
            continue
        zs = [p[2] for p in part]
        if min(zs) > a.z+bake.HEIGHT+bake.CH or max(zs) < a.z-bake.CH:
            continue
        assert kind == bake.A_GROUND and min(zs)>=a.z-bake.CH and max(zs)<=a.z+bake.CH, (t,zs)
        heights.extend(zs)
        # Subtract the projected counterclockwise ground triangle. Each outside
        # piece is still convex and is tested against the remaining triangles.
        rest = []
        for poly in uncovered:
            for v,w in zip(t,np.roll(t,-1,axis=0)):
                def side(p):
                    return (w[0]-v[0])*(p[1]-v[1])-(w[1]-v[1])*(p[0]-v[0])
                outside = clip(poly,lambda p:-side(p))
                if area(outside)>0:
                    rest.append(outside)
                poly = clip(poly,side)
        uncovered = rest
    assert math.isclose(sum(map(area,uncovered)),0,abs_tol=1e-12),sum(map(area,uncovered))
    print('Clear %.3f yd x %.3f yd swept rectangle; floor %.4f..%.4f yd' % (length+2*r,2*r,min(heights),max(heights)))


if __name__ == '__main__':
    lua = plan_replay.runtime(60)
    for link in lua.eval("WC.Travel.Data.passages").values():
        check(link)
