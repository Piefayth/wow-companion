"""Check the shipped openings and exercise a continuous body sweep on synthetic geometry.
Add --local-geometry to certify the sweeps against installed client collision.

    python -I tools/guard.py tools/test_passages.py
"""
import argparse
import hashlib
import math
from pathlib import Path
from types import SimpleNamespace
import numpy as np
import plan_replay
from harness_walk import bake, TILE, ramp, wall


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


def jump_sweep(T, A, a, b, length, r, basis, origin):
    """Bound both directions of a controlled jump. Test the lower arc against
    ground and liquids and reserve headroom above the higher arc."""
    peak = min(a.z, b.z) + bake.STEP
    u, v = math.sqrt(peak - a.z), math.sqrt(peak - b.z)

    def foot(x):
        return peak - (u - (u + v) * min(1, max(0, x / length)))**2

    radius = bake.RADIUS
    supports = set()
    for t, kind in zip(T, A):
        if t[:, 2].max() < min(a.z, b.z):
            continue
        face = t.copy()
        face[:, :2] = (face[:, :2] - origin) @ basis.T
        part = list(face)
        for i, (lo, hi) in enumerate(((-radius, length + radius), (-r, r))):
            part = clip(clip(part, lambda p: p[i] - lo), lambda p: hi - p[i])
        if not part:
            continue
        support = False
        if kind == bake.A_GROUND and np.linalg.det(face[1:, :2] - face[0, :2]):
            for x, z in ((0, a.z), (length, b.z)):
                uv = np.linalg.solve((face[1:, :2] - face[0, :2]).T, [x, 0] - face[0, :2])
                if min(uv) >= 0 and sum(uv) <= 1 and abs(face[0, 2] + uv @ (face[1:, 2] - face[0, 2]) - z) < .00001:
                    support = True
                    supports.add(x)
        # An inclined floor can rise across the width of the feet. Obstacles
        # and liquids must clear the entire swept body without this allowance.
        allowance = r * math.tan(math.radians(bake.SLOPE)) if support else 0
        # A concave parabola minus an affine face has its minimum at a vertex.
        # Include both creases where the front or back of the body lands.
        for edge in (radius, length - radius):
            for side in (-1, 1):
                for x, _, z in clip(part, lambda p: side * (p[0] - edge)):
                    assert z <= min(foot(x-radius), foot(x+radius)) + allowance, ("jump obstructed", face)
    assert len(supports) == 2, "missing takeoff or landing"


def check(link, triangles):
    a, b = link.stops[1], link.stops[2]
    if len(link.stops) == 3:
        if triangles:
            ty, tx = 31 - np.floor(np.array([a.x, a.y]) / TILE).astype(int)
            faces, kinds = triangles(int(a.c), int(tx), int(ty))[:2]
            face = np.array([[p.x, p.y, p.z] for p in (a, b, link.stops[3])])
            assert any(np.any(np.all(faces[kinds == bake.A_GROUND] == np.roll(face, i, 0), axis=(1, 2)))
                       for i in range(3)), "missing collision face"
        return
    assert a.c == b.c
    s, e = np.array([a.x, a.y]), np.array([b.x, b.y])
    length = np.linalg.norm(e-s)
    assert length > 0 and (link.halfWidth or 0) >= 0
    u = (e-s)/length
    basis = np.array([u, [-u[1], u[0]]])
    # Includes a full body radius at each end and across the whole steerable strip.
    r = bake.RADIUS + (link.halfWidth or 0)
    bounds = [(-r, length+r), (-r, r)]
    box = [np.array([x,y]) for x,y in [(-r,-r),(length+r,-r),(length+r,r),(-r,r)]]
    world = s + np.array(box) @ basis
    (ty, tx) = 31 - np.floor(world[0]/TILE).astype(int)
    assert np.all(31-np.floor(world/TILE) == (ty,tx))
    assert not link.riseFrom or 0 < link.riseFrom < length
    slope = (b.z-a.z)/(length-(link.riseFrom or 0))
    assert abs(slope) <= math.tan(math.radians(bake.SLOPE)), "slope"
    if link.motion == "leap":
        assert abs(a.z-b.z) < bake.STEP
    if triangles is None:
        return
    geometry = triangles(int(a.c), int(tx), int(ty))
    T, A = geometry[:2]
    if link.motion == "leap":
        liquid = geometry[2]
        T, A = np.concatenate([T, liquid]), np.r_[A, np.zeros(len(liquid))]
    mask = (T.min(1) <= [*world.max(0), max(a.z,b.z)+bake.HEIGHT+bake.STEP]).all(1) & (T.max(1) >= [*world.min(0), min(a.z,b.z)-bake.STEP]).all(1)
    if link.motion == "leap":
        jump_sweep(T[mask], A[mask], a, b, length, r, basis, s)
        return
    # Subdivide at the crease. Height relative to each plane is affine:
    # its extrema occur at clipped vertices, including vertical obstacles.
    tolerance = bake.STEP/2 if link.riseFrom else bake.CH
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
        if link.riseFrom:
            part = clip(part, lambda p: p[0]-link.riseFrom) + clip(part, lambda p: link.riseFrom-p[0])
        offsets = [p[2]-a.z-slope*max(0,p[0]-(link.riseFrom or 0)) for p in part]
        if min(offsets) > bake.HEIGHT+tolerance or max(offsets) < -tolerance:
            continue
        assert kind == bake.A_GROUND and max(map(abs, offsets))<=tolerance, ("blocked", t, offsets)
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
    assert math.isclose(sum(map(area,uncovered)),0,abs_tol=1e-12), ("missing floor", sum(map(area, uncovered)))
    print('Clear %.3f yd x %.3f yd swept rectangle; floor %.4f..%.4f yd' % (length+2*r,2*r,min(heights),max(heights)))


def synthetic():
    def sweep(faces, rise=0, failure=None, motion=None):
        a = SimpleNamespace(c=1, x=10, y=10, z=0)
        b = SimpleNamespace(c=1, x=14, y=10, z=rise)
        link = SimpleNamespace(stops={1:a, 2:b}, halfWidth=.5, riseFrom=None, motion=motion)
        try:
            check(link, lambda *_: (np.array(faces), np.full(len(faces), bake.A_GROUND), np.empty((0,3,3))))
        except AssertionError as error:
            if not failure or failure not in str(error):
                raise
        else:
            assert not failure, failure

    left = ramp(9, 12, 9, 11, 0, 0)
    right = ramp(12, 15, 9, 11, 0, 0)
    gap = ramp(9, 11, 9, 11, 0, 0) + ramp(13, 15, 9, 11, 0, 0)
    sweep(gap, motion="leap")
    sweep(gap + wall(12, 9, 11, 0, 2), motion="leap", failure="jump obstructed")
    sweep(left, motion="leap", failure="missing takeoff")
    sweep(left + right)
    sweep(left + right + wall(12, 10.6, 11, 0, 2), failure="blocked")
    sweep(left, failure="missing floor")
    sweep(left + ramp(12.01, 15, 9, 11, 0, 0), failure="missing floor")
    sweep(left + right, rise=5, failure="slope")
    sweep(ramp(9, 15, 9, 11, 0, 1.25), rise=1)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--local-geometry", action="store_true", help="certify every crossing against installed client collision")
    local = parser.parse_args().local_geometry
    synthetic()
    lua = plan_replay.runtime(60)
    data = lua.globals().WC.Travel.Data
    assert len(data.passages) and len(data.surveys)
    links = [*data.passages.values(), *data.surveys.values()]
    for link in links:
        check(link, bake.inputs if local else None)
    for link in data.surveys.values():
        lua.eval("""function(link)
            local T,hold=WC.Travel,{}
            local a,b=unpack(link.stops)
            while not T.Load(a.c,a.x,a.y,hold) do end
            local at=assert(T.Locate(a.c,a.x,a.y,a.z))
            for _,p in ipairs(link.stops) do
                local node=assert(T.Locate(p.c,p.x,p.y,p.z))
                assert(not at.off and not node.off and at.a==node.a and at.p==node.p)
            end
            local other=T.Locate(b.c,b.x,b.y,b.z+10)
            assert(not other or other.off or other.p~=at.p)
        end""")(link)
    print(f"Synthetic sweep and shipped positions passed for {len(links)} links")
    if local:
        storage, _ = bake.setup(int(links[0].stops[1].c))
        source = Path(plan_replay.ADDON) / "WowCompanion_Travel"
        definitions = hashlib.sha256(b"".join((source / f).read_bytes() for f in ["Travel.lua", "TravelData.lua"]))
        print("Local geometry certified", storage.version, bake.settings(storage), definitions.hexdigest())
